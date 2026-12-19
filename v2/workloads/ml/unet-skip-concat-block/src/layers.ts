/**
 * Core SIMD128 2D tensor layers: GroupNorm + SiLU, Conv3x3, Conv1x1,
 * MaxPool2x2, Upsample2x2, and bulk-memory channel concatenation.
 */

@inline
export function siluScalar(x: f32): f32 {
  const clamped = Mathf.min(Mathf.max(x, -12.0), 12.0);
  return x / (1.0 + Mathf.exp(-clamped));
}

export function groupNormSiLU(
  srcPtr: usize,
  dstPtr: usize,
  gammaPtr: usize,
  betaPtr: usize,
  c: i32,
  hw: i32,
  numGroups: i32
): void {
  const chPerGroup = c / numGroups;
  const groupElems = chPerGroup * hw;
  const invN: f32 = 1.0 / <f32>groupElems;

  for (let g: i32 = 0; g < numGroups; g++) {
    const chStart = g * chPerGroup;
    const baseOff: usize = <usize>(chStart * hw) << 2;

    let vSum = f32x4.splat(0.0);
    for (let i: i32 = 0; i < groupElems; i += 4) {
      vSum = f32x4.add(vSum, v128.load(srcPtr + baseOff + (<usize>i << 2)));
    }
    const mean: f32 =
      (f32x4.extract_lane(vSum, 0) +
        f32x4.extract_lane(vSum, 1) +
        f32x4.extract_lane(vSum, 2) +
        f32x4.extract_lane(vSum, 3)) *
      invN;

    const vMean = f32x4.splat(mean);
    let vVar = f32x4.splat(0.0);
    for (let i: i32 = 0; i < groupElems; i += 4) {
      const diff = f32x4.sub(v128.load(srcPtr + baseOff + (<usize>i << 2)), vMean);
      vVar = f32x4.add(vVar, f32x4.mul(diff, diff));
    }
    const variance: f32 =
      (f32x4.extract_lane(vVar, 0) +
        f32x4.extract_lane(vVar, 1) +
        f32x4.extract_lane(vVar, 2) +
        f32x4.extract_lane(vVar, 3)) *
      invN;
    const invStd: f32 = 1.0 / Mathf.sqrt(variance + 1e-5);

    for (let ch: i32 = chStart; ch < chStart + chPerGroup; ch++) {
      const gm = load<f32>(gammaPtr + (<usize>ch << 2));
      const bt = load<f32>(betaPtr + (<usize>ch << 2));
      const scale = gm * invStd;
      const shift = bt - mean * scale;
      const chOff: usize = <usize>(ch * hw) << 2;

      for (let i: i32 = 0; i < hw; i++) {
        const off: usize = chOff + (<usize>i << 2);
        const norm = load<f32>(srcPtr + off) * scale + shift;
        store<f32>(dstPtr + off, siluScalar(norm));
      }
    }
  }
}

export function conv3x3Simd(
  srcPtr: usize,
  dstPtr: usize,
  wPtr: usize,
  bPtr: usize,
  inC: i32,
  outC: i32,
  h: i32,
  w: i32
): void {
  const hw = h * w;
  const kPerOc = inC * 9;

  for (let oc: i32 = 0; oc < outC; oc++) {
    const bias = load<f32>(bPtr + (<usize>oc << 2));
    const vBias = f32x4.splat(bias);
    const outPlane: usize = dstPtr + (<usize>(oc * hw) << 2);
    for (let i: i32 = 0; i < hw; i += 4) {
      v128.store(outPlane + (<usize>i << 2), vBias);
    }

    const wOcBase: usize = wPtr + (<usize>(oc * kPerOc) << 2);
    for (let ic: i32 = 0; ic < inC; ic++) {
      const inPlane: usize = srcPtr + (<usize>(ic * hw) << 2);
      const wIcBase: usize = wOcBase + (<usize>(ic * 9) << 2);

      for (let ky: i32 = 0; ky < 3; ky++) {
        for (let kx: i32 = 0; kx < 3; kx++) {
          const wt = load<f32>(wIcBase + (<usize>(ky * 3 + kx) << 2));
          const vWt = f32x4.splat(wt);

          for (let oy: i32 = 0; oy < h; oy++) {
            const iy = oy + ky - 1;
            if (iy < 0 || iy >= h) continue;
            const inRow = inPlane + (<usize>(iy * w) << 2);
            const outRow = outPlane + (<usize>(oy * w) << 2);

            const oxStart: i32 = kx == 0 ? 1 : 0;
            const oxEnd: i32 = kx == 2 ? w - 1 : w;
            let ox = oxStart;
            while (ox + 4 <= oxEnd) {
              const ix = ox + kx - 1;
              const vx = v128.load(inRow + (<usize>ix << 2));
              const op = outRow + (<usize>ox << 2);
              v128.store(op, f32x4.add(v128.load(op), f32x4.mul(vx, vWt)));
              ox += 4;
            }
            while (ox < oxEnd) {
              const ix = ox + kx - 1;
              const op = outRow + (<usize>ox << 2);
              store<f32>(op, load<f32>(op) + load<f32>(inRow + (<usize>ix << 2)) * wt);
              ox++;
            }
          }
        }
      }
    }
  }
}

export function conv1x1AddSimd(
  srcPtr: usize,
  dstPtr: usize,
  wPtr: usize,
  bPtr: usize,
  inC: i32,
  outC: i32,
  hw: i32,
  accumulateToDst: bool
): void {
  for (let oc: i32 = 0; oc < outC; oc++) {
    const outPlane: usize = dstPtr + (<usize>(oc * hw) << 2);
    const bias = bPtr != 0 ? load<f32>(bPtr + (<usize>oc << 2)) : <f32>0.0;
    if (!accumulateToDst) {
      const vBias = f32x4.splat(bias);
      for (let i: i32 = 0; i < hw; i += 4) {
        v128.store(outPlane + (<usize>i << 2), vBias);
      }
    } else if (bias != 0.0) {
      const vBias = f32x4.splat(bias);
      for (let i: i32 = 0; i < hw; i += 4) {
        const op = outPlane + (<usize>i << 2);
        v128.store(op, f32x4.add(v128.load(op), vBias));
      }
    }

    for (let ic: i32 = 0; ic < inC; ic++) {
      const wt = load<f32>(wPtr + (<usize>(oc * inC + ic) << 2));
      const vWt = f32x4.splat(wt);
      const inPlane: usize = srcPtr + (<usize>(ic * hw) << 2);
      for (let i: i32 = 0; i < hw; i += 4) {
        const off: usize = <usize>i << 2;
        const op = outPlane + off;
        v128.store(op, f32x4.add(v128.load(op), f32x4.mul(v128.load(inPlane + off), vWt)));
      }
    }
  }
}

export function addResidualSimd(dstPtr: usize, skipPtr: usize, elems: i32): void {
  for (let i: i32 = 0; i < elems; i += 4) {
    const off: usize = <usize>i << 2;
    const dp = dstPtr + off;
    v128.store(dp, f32x4.add(v128.load(dp), v128.load(skipPtr + off)));
  }
}

export function maxPool2x2(srcPtr: usize, dstPtr: usize, c: i32, h: i32, w: i32): void {
  const outH = h >> 1;
  const outW = w >> 1;
  const inHw = h * w;
  const outHw = outH * outW;

  for (let ch: i32 = 0; ch < c; ch++) {
    const inPlane: usize = srcPtr + (<usize>(ch * inHw) << 2);
    const outPlane: usize = dstPtr + (<usize>(ch * outHw) << 2);
    for (let oy: i32 = 0; oy < outH; oy++) {
      const iy0 = (oy * 2) * w;
      const iy1 = iy0 + w;
      for (let ox: i32 = 0; ox < outW; ox++) {
        const ix0 = ox * 2;
        const a = load<f32>(inPlane + (<usize>(iy0 + ix0) << 2));
        const b = load<f32>(inPlane + (<usize>(iy0 + ix0 + 1) << 2));
        const c0 = load<f32>(inPlane + (<usize>(iy1 + ix0) << 2));
        const d = load<f32>(inPlane + (<usize>(iy1 + ix0 + 1) << 2));
        const m0 = a > b ? a : b;
        const m1 = c0 > d ? c0 : d;
        store<f32>(outPlane + (<usize>(oy * outW + ox) << 2), m0 > m1 ? m0 : m1);
      }
    }
  }
}

export function upsampleNearest2x2(srcPtr: usize, dstPtr: usize, c: i32, h: i32, w: i32): void {
  const outH = h * 2;
  const outW = w * 2;
  const inHw = h * w;
  const outHw = outH * outW;

  for (let ch: i32 = 0; ch < c; ch++) {
    const inPlane: usize = srcPtr + (<usize>(ch * inHw) << 2);
    const outPlane: usize = dstPtr + (<usize>(ch * outHw) << 2);
    for (let iy: i32 = 0; iy < h; iy++) {
      const oy0 = iy * 2;
      const oy1 = oy0 + 1;
      for (let ix: i32 = 0; ix < w; ix++) {
        const val = load<f32>(inPlane + (<usize>(iy * w + ix) << 2));
        const ox = ix * 2;
        store<f32>(outPlane + (<usize>(oy0 * outW + ox) << 2), val);
        store<f32>(outPlane + (<usize>(oy0 * outW + ox + 1) << 2), val);
        store<f32>(outPlane + (<usize>(oy1 * outW + ox) << 2), val);
        store<f32>(outPlane + (<usize>(oy1 * outW + ox + 1) << 2), val);
      }
    }
  }
}

export function concatChannels(
  upPtr: usize,
  skipPtr: usize,
  dstPtr: usize,
  cUp: i32,
  cSkip: i32,
  hw: i32
): void {
  const upBytes: usize = <usize>(cUp * hw) << 2;
  const skipBytes: usize = <usize>(cSkip * hw) << 2;
  memory.copy(dstPtr, upPtr, upBytes);
  memory.copy(dstPtr + upBytes, skipPtr, skipBytes);
}
