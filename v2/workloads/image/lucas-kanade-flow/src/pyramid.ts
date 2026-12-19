import {
  LVL_H,
  LVL_OFF,
  LVL_W,
  PYR_LEVELS,
  loadF32,
  scratch_ptr,
  storeF32,
} from "./memory_layout";

@inline
function clampIdx(i: i32, n: i32): i32 {
  if (i < 0) return 0;
  if (i >= n) return n - 1;
  return i;
}

/// Downsample level L -> level L+1 via separable 5-tap Gaussian [1, 4, 6, 4, 1]/16 + SIMD128.
function downsampleLevel(pyrPtr: usize, srcLvl: i32): void {
  const sw = LVL_W[srcLvl];
  const sh = LVL_H[srcLvl];
  const dw = LVL_W[srcLvl + 1];
  const dh = LVL_H[srcLvl + 1];
  const srcBase = pyrPtr + <usize>(LVL_OFF[srcLvl] << 2);
  const dstBase = pyrPtr + <usize>(LVL_OFF[srcLvl + 1] << 2);

  // Horizontal 5-tap pass into scratch (dw x sh)
  for (let y: i32 = 0; y < sh; y++) {
    const sRow = y * sw;
    const dRow = y * dw;
    for (let x: i32 = 0; x < dw; x++) {
      const cx = x * 2;
      const v: f32 =
        <f32>0.0625 * (loadF32(srcBase, sRow + clampIdx(cx - 2, sw)) + loadF32(srcBase, sRow + clampIdx(cx + 2, sw))) +
        <f32>0.25 * (loadF32(srcBase, sRow + clampIdx(cx - 1, sw)) + loadF32(srcBase, sRow + clampIdx(cx + 1, sw))) +
        <f32>0.375 * loadF32(srcBase, sRow + cx);
      storeF32(scratch_ptr, dRow + x, v);
    }
  }

  // Vertical 5-tap pass using SIMD128 across 4 columns at a time
  const w0 = f32x4.splat(0.0625);
  const w1 = f32x4.splat(0.25);
  const w2 = f32x4.splat(0.375);

  for (let y: i32 = 0; y < dh; y++) {
    const cy = y * 2;
    const rM2 = <usize>(clampIdx(cy - 2, sh) * dw * 4);
    const rM1 = <usize>(clampIdx(cy - 1, sh) * dw * 4);
    const r0 = <usize>(cy * dw * 4);
    const rP1 = <usize>(clampIdx(cy + 1, sh) * dw * 4);
    const rP2 = <usize>(clampIdx(cy + 2, sh) * dw * 4);
    const dstOff = dstBase + <usize>(y * dw * 4);

    let x: i32 = 0;
    for (; x + 4 <= dw; x += 4) {
      const bx = <usize>(x * 4);
      const pm2 = v128.load(scratch_ptr + rM2 + bx);
      const pm1 = v128.load(scratch_ptr + rM1 + bx);
      const p0 = v128.load(scratch_ptr + r0 + bx);
      const pp1 = v128.load(scratch_ptr + rP1 + bx);
      const pp2 = v128.load(scratch_ptr + rP2 + bx);

      const s0 = f32x4.mul(f32x4.add(pm2, pp2), w0);
      const s1 = f32x4.mul(f32x4.add(pm1, pp1), w1);
      const s2 = f32x4.mul(p0, w2);
      v128.store(dstOff + bx, f32x4.add(s2, f32x4.add(s0, s1)));
    }
  }
}

/// Compute central-difference spatial gradients (Ix, Iy) across all 4 pyramid levels using SIMD128.
export function buildPyramidAndGradients(
  pyrPtr: usize,
  gxPtr: usize,
  gyPtr: usize
): void {
  for (let lvl: i32 = 0; lvl < PYR_LEVELS - 1; lvl++) {
    downsampleLevel(pyrPtr, lvl);
  }

  const half = f32x4.splat(0.5);
  for (let lvl: i32 = 0; lvl < PYR_LEVELS; lvl++) {
    const w = LVL_W[lvl];
    const h = LVL_H[lvl];
    const offBytes = <usize>(LVL_OFF[lvl] << 2);
    const src = pyrPtr + offBytes;
    const gx = gxPtr + offBytes;
    const gy = gyPtr + offBytes;

    for (let y: i32 = 0; y < h; y++) {
      const ym = y > 0 ? y - 1 : 0;
      const yp = y + 1 < h ? y + 1 : h - 1;
      const row = y * w;
      const rowM = ym * w;
      const rowP = yp * w;

      storeF32(gx, row, loadF32(src, row + 1) - loadF32(src, row));
      storeF32(gy, row, 0.5 * (loadF32(src, rowP) - loadF32(src, rowM)));

      let x: i32 = 1;
      for (; x + 4 <= w - 1; x += 4) {
        const xp = v128.load(src + <usize>((row + x + 1) << 2));
        const xm = v128.load(src + <usize>((row + x - 1) << 2));
        const ypV = v128.load(src + <usize>((rowP + x) << 2));
        const ymV = v128.load(src + <usize>((rowM + x) << 2));

        v128.store(gx + <usize>((row + x) << 2), f32x4.mul(f32x4.sub(xp, xm), half));
        v128.store(gy + <usize>((row + x) << 2), f32x4.mul(f32x4.sub(ypV, ymV), half));
      }

      for (; x < w; x++) {
        const xr = x + 1 < w ? x + 1 : w - 1;
        const xl = x - 1;
        storeF32(gx, row + x, 0.5 * (loadF32(src, row + xr) - loadF32(src, row + xl)));
        storeF32(gy, row + x, 0.5 * (loadF32(src, rowP + x) - loadF32(src, rowM + x)));
      }
    }
  }
}
