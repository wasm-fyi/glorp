import { arenaAllocF32, Rng } from "./arena";
import { batchNorm3dLeakyRelu, conv3d } from "./conv3d";
import { allocWeightsF32, Tensor5D } from "./tensor5d";

export function maxPool3d2x2x2(input: Tensor5D): Tensor5D {
  const outD = input.d >> 1;
  const outH = input.h >> 1;
  const outW = input.w >> 1;
  const out = new Tensor5D(input.n, input.c, outD, outH, outW);

  for (let ni: i32 = 0; ni < input.n; ni++) {
    for (let ci: i32 = 0; ci < input.c; ci++) {
      for (let od: i32 = 0; od < outD; od++) {
        const id = od << 1;
        for (let oh: i32 = 0; oh < outH; oh++) {
          const ih = oh << 1;
          for (let ow: i32 = 0; ow < outW; ow++) {
            const iw = ow << 1;
            let m = input.get(ni, ci, id, ih, iw);
            for (let dd: i32 = 0; dd < 2; dd++) {
              for (let dh: i32 = 0; dh < 2; dh++) {
                for (let dw: i32 = 0; dw < 2; dw++) {
                  const v = input.get(ni, ci, id + dd, ih + dh, iw + dw);
                  if (v > m) m = v;
                }
              }
            }
            out.set(ni, ci, od, oh, ow, m);
          }
        }
      }
    }
  }
  return out;
}

export function residualAdd5d(dst: Tensor5D, src: Tensor5D): void {
  const total = dst.size;
  let i: i32 = 0;
  for (; i + 4 <= total; i += 4) {
    const dp = dst.ptr + <usize>(i << 2);
    const sp = src.ptr + <usize>(i << 2);
    v128.store(dp, f32x4.add(v128.load(dp), v128.load(sp)));
  }
  for (; i < total; i++) {
    const dp = dst.ptr + <usize>(i << 2);
    const sp = src.ptr + <usize>(i << 2);
    store<f32>(dp, load<f32>(dp) + load<f32>(sp));
  }
}

/**
 * Factorized R(2+1)D Spatiotemporal Residual Block:
 *   Spatial 1x3x3 Conv3D -> BN+LeakyReLU -> Temporal 3x1x1 Conv3D -> BN+LeakyReLU + Skip
 */
export function r2Plus1dBlock(input: Tensor5D, rng: Rng): Tensor5D {
  const c = input.c;
  const wSpatial = allocWeightsF32(c * c * 1 * 3 * 3, rng, 0.0625);
  const bSpatial = allocWeightsF32(c, rng, 0.03125);
  const g1 = allocWeightsF32(c, rng, 0.125);
  for (let i: i32 = 0; i < c; i++) {
    store<f32>(g1 + <usize>(i << 2), 0.75 + load<f32>(g1 + <usize>(i << 2)) * 0.25);
  }
  const b1 = allocWeightsF32(c, rng, 0.03125);

  const mid = conv3d(input, wSpatial, bSpatial, c, 1, 3, 3, 0, 1, 1, 1, 1, 1);
  batchNorm3dLeakyRelu(mid, g1, b1, 0.125);

  const wTemp = allocWeightsF32(c * c * 3 * 1 * 1, rng, 0.0625);
  const bTemp = allocWeightsF32(c, rng, 0.03125);
  const g2 = allocWeightsF32(c, rng, 0.125);
  for (let i: i32 = 0; i < c; i++) {
    store<f32>(g2 + <usize>(i << 2), 0.75 + load<f32>(g2 + <usize>(i << 2)) * 0.25);
  }
  const b2 = allocWeightsF32(c, rng, 0.03125);

  const out = conv3d(mid, wTemp, bTemp, c, 3, 1, 1, 1, 0, 0, 1, 1, 1);
  residualAdd5d(out, input);
  batchNorm3dLeakyRelu(out, g2, b2, 0.125);
  return out;
}

export function globalAvgPool3dAndLinear(
  t: Tensor5D,
  numClasses: i32,
  rng: Rng
): usize {
  const pooled = arenaAllocF32(t.c);
  const invVol: f32 = 1.0 / <f32>(t.d * t.h * t.w);
  for (let ci: i32 = 0; ci < t.c; ci++) {
    let sum: f32 = 0.0;
    const base = t.index(0, ci, 0, 0, 0);
    const vol = t.d * t.h * t.w;
    for (let i: i32 = 0; i < vol; i++) {
      sum += load<f32>(base + <usize>(i << 2));
    }
    store<f32>(pooled + <usize>(ci << 2), sum * invVol);
  }

  const wLin = allocWeightsF32(numClasses * t.c, rng, 0.125);
  const bLin = allocWeightsF32(numClasses, rng, 0.03125);
  const logits = arenaAllocF32(numClasses);

  for (let k: i32 = 0; k < numClasses; k++) {
    let acc: f32 = load<f32>(bLin + <usize>(k << 2));
    for (let ci: i32 = 0; ci < t.c; ci++) {
      acc += load<f32>(wLin + <usize>((k * t.c + ci) << 2)) * load<f32>(pooled + <usize>(ci << 2));
    }
    store<f32>(logits + <usize>(k << 2), acc);
  }

  // Numerically stable softmax
  let maxLogit = load<f32>(logits);
  for (let k: i32 = 1; k < numClasses; k++) {
    const v = load<f32>(logits + <usize>(k << 2));
    if (v > maxLogit) maxLogit = v;
  }
  let sumExp: f32 = 0.0;
  for (let k: i32 = 0; k < numClasses; k++) {
    const e = Mathf.exp(load<f32>(logits + <usize>(k << 2)) - maxLogit);
    store<f32>(logits + <usize>(k << 2), e);
    sumExp += e;
  }
  const invSum: f32 = 1.0 / sumExp;
  for (let k: i32 = 0; k < numClasses; k++) {
    const p = logits + <usize>(k << 2);
    store<f32>(p, load<f32>(p) * invSum);
  }
  return logits;
}
