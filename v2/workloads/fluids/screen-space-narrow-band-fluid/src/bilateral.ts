import {
  BG_DEPTH,
  H,
  NPIX_BYTES,
  W,
  depthSmoothPtr,
  depthTmpPtr,
  loadF32,
  thickSmoothPtr,
  thickTmpPtr,
} from "./buffers";

@inline
function fastGauss4(x2: v128): v128 {
  const one = f32x4.splat(1.0);
  const half = f32x4.splat(0.5);
  const x4 = f32x4.mul(x2, x2);
  const denom = f32x4.add(one, f32x4.add(x2, f32x4.mul(half, x4)));
  return f32x4.div(one, denom);
}

@inline
function clampI32(v: i32, lo: i32, hi: i32): i32 {
  return v < lo ? lo : (v > hi ? hi : v);
}

export function bilateralNarrowBandFilter(
  depthSrcPtr: usize,
  thickSrcPtr: usize,
  radius: i32,
  sigmaSpatial: f32,
  sigmaDepth: f32,
  narrowBand: f32
): void {
  const inv2SigS2: f32 = <f32>0.5 / (sigmaSpatial * sigmaSpatial);
  const inv2SigD2: f32 = <f32>0.5 / (sigmaDepth * sigmaDepth);

  const vBgThresh = f32x4.splat(BG_DEPTH * <f32>0.5);
  const vBand = f32x4.splat(narrowBand);
  const vInv2SigD2 = f32x4.splat(inv2SigD2);
  const vZero = f32x4.splat(0.0);
  const vEps = f32x4.splat(1e-6);

  // 1. Horizontal pass
  for (let y: i32 = 0; y < H; y++) {
    const rowOff: usize = <usize>(y * W) << 2;
    for (let x: i32 = 0; x < W; x += 4) {
      const centerOff = rowOff + (<usize>x << 2);
      const d0 = v128.load(depthSrcPtr + centerOff);
      const isFluid = f32x4.lt(d0, vBgThresh);

      let sumD = vZero;
      let sumW = vZero;
      let sumT = vZero;
      let sumTW = vZero;

      for (let k: i32 = -radius; k <= radius; k++) {
        const ws: f32 = <f32>1.0 / (<f32>1.0 + <f32>(k * k) * inv2SigS2);
        const vWs = f32x4.splat(ws);

        let dTap: v128;
        let tTap: v128;
        if (x + k >= 0 && x + k + 3 < W) {
          const tapOff = rowOff + (<usize>(x + k) << 2);
          dTap = v128.load(depthSrcPtr + tapOff);
          tTap = v128.load(thickSrcPtr + tapOff);
        } else {
          const x0 = clampI32(x + k + 0, 0, W - 1);
          const x1 = clampI32(x + k + 1, 0, W - 1);
          const x2 = clampI32(x + k + 2, 0, W - 1);
          const x3 = clampI32(x + k + 3, 0, W - 1);
          const rowBase = y * W;
          dTap = f32x4(
            loadF32(depthSrcPtr, rowBase + x0),
            loadF32(depthSrcPtr, rowBase + x1),
            loadF32(depthSrcPtr, rowBase + x2),
            loadF32(depthSrcPtr, rowBase + x3)
          );
          tTap = f32x4(
            loadF32(thickSrcPtr, rowBase + x0),
            loadF32(thickSrcPtr, rowBase + x1),
            loadF32(thickSrcPtr, rowBase + x2),
            loadF32(thickSrcPtr, rowBase + x3)
          );
        }

        const diff = f32x4.abs(f32x4.sub(dTap, d0));
        const inBand = v128.and(f32x4.lt(dTap, vBgThresh), f32x4.lt(diff, vBand));
        const r2 = f32x4.mul(f32x4.mul(diff, diff), vInv2SigD2);
        const wRange = fastGauss4(r2);
        const w = v128.and(f32x4.mul(vWs, wRange), inBand);

        sumD = f32x4.add(sumD, f32x4.mul(dTap, w));
        sumW = f32x4.add(sumW, w);

        sumT = f32x4.add(sumT, f32x4.mul(tTap, vWs));
        sumTW = f32x4.add(sumTW, vWs);
      }

      const safeW = f32x4.max(sumW, vEps);
      const outD = v128.bitselect(f32x4.div(sumD, safeW), d0, isFluid);
      const outT = f32x4.div(sumT, sumTW);
      v128.store(depthTmpPtr + centerOff, outD);
      v128.store(thickTmpPtr + centerOff, outT);
    }
  }

  // 2. Vertical pass
  for (let y: i32 = 0; y < H; y++) {
    const rowOff: usize = <usize>(y * W) << 2;
    for (let x: i32 = 0; x < W; x += 4) {
      const centerOff = rowOff + (<usize>x << 2);
      const d0 = v128.load(depthTmpPtr + centerOff);
      const isFluid = f32x4.lt(d0, vBgThresh);

      let sumD = vZero;
      let sumW = vZero;
      let sumT = vZero;
      let sumTW = vZero;

      for (let k: i32 = -radius; k <= radius; k++) {
        const yy = clampI32(y + k, 0, H - 1);
        const tapOff: usize = (<usize>(yy * W + x)) << 2;
        const dTap = v128.load(depthTmpPtr + tapOff);
        const tTap = v128.load(thickTmpPtr + tapOff);

        const ws: f32 = <f32>1.0 / (<f32>1.0 + <f32>(k * k) * inv2SigS2);
        const vWs = f32x4.splat(ws);

        const diff = f32x4.abs(f32x4.sub(dTap, d0));
        const inBand = v128.and(f32x4.lt(dTap, vBgThresh), f32x4.lt(diff, vBand));
        const r2 = f32x4.mul(f32x4.mul(diff, diff), vInv2SigD2);
        const w = v128.and(f32x4.mul(vWs, fastGauss4(r2)), inBand);

        sumD = f32x4.add(sumD, f32x4.mul(dTap, w));
        sumW = f32x4.add(sumW, w);
        sumT = f32x4.add(sumT, f32x4.mul(tTap, vWs));
        sumTW = f32x4.add(sumTW, vWs);
      }

      const safeW = f32x4.max(sumW, vEps);
      const outD = v128.bitselect(f32x4.div(sumD, safeW), d0, isFluid);
      const outT = f32x4.div(sumT, sumTW);
      v128.store(depthSmoothPtr + centerOff, outD);
      v128.store(thickSmoothPtr + centerOff, outT);
    }
  }

  memory.copy(depthTmpPtr, depthSmoothPtr, NPIX_BYTES);
  memory.copy(thickTmpPtr, thickSmoothPtr, NPIX_BYTES);
}
