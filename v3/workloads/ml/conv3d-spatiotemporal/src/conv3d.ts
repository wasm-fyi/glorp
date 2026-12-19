import { arenaAllocF32, arenaRestore, arenaSave } from "./arena";
import { Tensor5D } from "./tensor5d";

/**
 * 3D Spatiotemporal Convolution on NCDHW 5D Tensor with arbitrary kernel (kd x kh x kw),
 * padding, and stride using Wasm 3.0 `f32x4.relaxed_madd` along width lanes.
 */
export function conv3d(
  input: Tensor5D,
  weightsPtr: usize, // [oc, ic, kd, kh, kw]
  biasPtr: usize,    // [oc]
  outChannels: i32,
  kd: i32,
  kh: i32,
  kw: i32,
  padD: i32,
  padH: i32,
  padW: i32,
  strideD: i32,
  strideH: i32,
  strideW: i32
): Tensor5D {
  const outD = (input.d + 2 * padD - kd) / strideD + 1;
  const outH = (input.h + 2 * padH - kh) / strideH + 1;
  const outW = (input.w + 2 * padW - kw) / strideW + 1;
  const output = new Tensor5D(input.n, outChannels, outD, outH, outW);

  const paddedW = input.w + 2 * padW;
  const paddedH = input.h + 2 * padH;
  const paddedD = input.d + 2 * padD;
  const padVolSize = paddedD * paddedH * paddedW;

  const mark = arenaSave();
  // Stage one input channel into zero-padded 3D slice for fast contiguous v128 loads
  const padBuf = arenaAllocF32(padVolSize);

  const wStrideIc = kd * kh * kw;
  const wStrideOc = input.c * wStrideIc;

  for (let ni: i32 = 0; ni < input.n; ni++) {
    // Initialize output channels with bias
    for (let oc: i32 = 0; oc < outChannels; oc++) {
      const bVal = load<f32>(biasPtr + <usize>(oc << 2));
      const bVec = f32x4.splat(bVal);
      const ocBase = output.index(ni, oc, 0, 0, 0);
      const vol = outD * outH * outW;
      let idx: i32 = 0;
      for (; idx + 4 <= vol; idx += 4) {
        v128.store(ocBase + <usize>(idx << 2), bVec);
      }
      for (; idx < vol; idx++) {
        store<f32>(ocBase + <usize>(idx << 2), bVal);
      }
    }

    for (let ic: i32 = 0; ic < input.c; ic++) {
      // Zero padded volume then copy valid slices via bulk memory.copy
      memory.fill(padBuf, 0, <usize>padVolSize << 2);
      const inRowBytes = <usize>input.w << 2;
      for (let di: i32 = 0; di < input.d; di++) {
        for (let hi: i32 = 0; hi < input.h; hi++) {
          const src = input.index(ni, ic, di, hi, 0);
          const dstOff = ((di + padD) * paddedH + (hi + padH)) * paddedW + padW;
          memory.copy(padBuf + <usize>(dstOff << 2), src, inRowBytes);
        }
      }

      for (let oc: i32 = 0; oc < outChannels; oc++) {
        const wBase = weightsPtr + <usize>((oc * wStrideOc + ic * wStrideIc) << 2);

        for (let od: i32 = 0; od < outD; od++) {
          const idBase = od * strideD;
          for (let oh: i32 = 0; oh < outH; oh++) {
            const ihBase = oh * strideH;
            const outRowPtr = output.index(ni, oc, od, oh, 0);

            for (let kdi: i32 = 0; kdi < kd; kdi++) {
              const id = idBase + kdi;
              for (let khi: i32 = 0; khi < kh; khi++) {
                const ih = ihBase + khi;
                const padRowPtr = padBuf + <usize>(((id * paddedH + ih) * paddedW) << 2);
                const wKhPtr = wBase + <usize>(((kdi * kh + khi) * kw) << 2);

                for (let kwi: i32 = 0; kwi < kw; kwi++) {
                  const wVal = load<f32>(wKhPtr + <usize>(kwi << 2));
                  if (wVal == 0.0) continue;
                  const wVec = f32x4.splat(wVal);

                  if (strideW == 1) {
                    let ow: i32 = 0;
                    for (; ow + 4 <= outW; ow += 4) {
                      const xVec = v128.load(padRowPtr + <usize>((ow + kwi) << 2));
                      const oPtr = outRowPtr + <usize>(ow << 2);
                      const acc = f32x4.relaxed_madd(xVec, wVec, v128.load(oPtr));
                      v128.store(oPtr, acc);
                    }
                    for (; ow < outW; ow++) {
                      const xVal = load<f32>(padRowPtr + <usize>((ow + kwi) << 2));
                      const oPtr = outRowPtr + <usize>(ow << 2);
                      store<f32>(oPtr, load<f32>(oPtr) + xVal * wVal);
                    }
                  } else {
                    for (let ow: i32 = 0; ow < outW; ow++) {
                      const iw = ow * strideW + kwi;
                      const xVal = load<f32>(padRowPtr + <usize>(iw << 2));
                      const oPtr = outRowPtr + <usize>(ow << 2);
                      store<f32>(oPtr, load<f32>(oPtr) + xVal * wVal);
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
  }

  arenaRestore(mark);
  return output;
}

/**
 * Fused 3D BatchNorm (per-channel scale & shift) + LeakyReLU using Wasm 3.0
 * `f32x4.relaxed_madd` and `f32x4.relaxed_laneselect`.
 */
export function batchNorm3dLeakyRelu(
  t: Tensor5D,
  gammaPtr: usize,
  betaPtr: usize,
  alpha: f32
): void {
  const zeroVec = f32x4.splat(0.0);
  const alphaVec = f32x4.splat(alpha);
  const vol = t.d * t.h * t.w;

  for (let ni: i32 = 0; ni < t.n; ni++) {
    for (let ci: i32 = 0; ci < t.c; ci++) {
      const g = load<f32>(gammaPtr + <usize>(ci << 2));
      const b = load<f32>(betaPtr + <usize>(ci << 2));
      const gVec = f32x4.splat(g);
      const bVec = f32x4.splat(b);
      const base = t.index(ni, ci, 0, 0, 0);

      let i: i32 = 0;
      for (; i + 4 <= vol; i += 4) {
        const ptr = base + <usize>(i << 2);
        const x = v128.load(ptr);
        const y = f32x4.relaxed_madd(x, gVec, bVec);
        const mask = f32x4.gt(y, zeroVec);
        const neg = f32x4.mul(y, alphaVec);
        const act = i32x4.relaxed_laneselect(y, neg, mask);
        v128.store(ptr, act);
      }
      for (; i < vol; i++) {
        const ptr = base + <usize>(i << 2);
        const y = load<f32>(ptr) * g + b;
        store<f32>(ptr, y > 0.0 ? y : y * alpha);
      }
    }
  }
}
