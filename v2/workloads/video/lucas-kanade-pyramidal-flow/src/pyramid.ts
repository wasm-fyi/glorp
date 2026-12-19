export const LEVELS: i32 = 4;
export const W0: i32 = 128;
export const H0: i32 = 96;

// Offsets in floats within a single 4-level pyramid (128x96 + 64x48 + 32x24 + 16x12 = 16320)
export const PYR_FLOATS: i32 = 16320;
export const LEVEL0_FLOATS: i32 = 12288;

@inline
export function levelWidth(level: i32): i32 {
  return W0 >> level;
}

@inline
export function levelHeight(level: i32): i32 {
  return H0 >> level;
}

@inline
export function levelOffsetFloats(level: i32): i32 {
  if (level == 0) return 0;
  if (level == 1) return 12288;
  if (level == 2) return 12288 + 3072;
  return 12288 + 3072 + 768;
}

@inline
function clampI32(v: i32, lo: i32, hi: i32): i32 {
  if (v < lo) return lo;
  if (v > hi) return hi;
  return v;
}

/**
 * Downsample src (srcW x srcH) -> dst ((srcW/2) x (srcH/2)) using 5-tap Gaussian [1,4,6,4,1]/16.
 * Uses temporary scratch row buffer (at least srcW * srcH floats) and SIMD128 horizontal pass.
 */
export function downsampleGaussian(
  srcPtr: usize,
  dstPtr: usize,
  scratchPtr: usize,
  srcW: i32,
  srcH: i32
): void {
  const dstW = srcW >> 1;
  const dstH = srcH >> 1;
  const inv16 = f32x4.splat(1.0 / 16.0);
  const w4 = f32x4.splat(4.0);
  const w6 = f32x4.splat(6.0);

  // Horizontal 5-tap blur into scratch (width = srcW, height = srcH)
  for (let y: i32 = 0; y < srcH; y++) {
    const rowIn = srcPtr + (<usize>(y * srcW) << 2);
    const rowOut = scratchPtr + (<usize>(y * srcW) << 2);

    // Left border (x = 0, 1)
    for (let x: i32 = 0; x < 2; x++) {
      const xm2 = load<f32>(rowIn + (<usize>clampI32(x - 2, 0, srcW - 1) << 2));
      const xm1 = load<f32>(rowIn + (<usize>clampI32(x - 1, 0, srcW - 1) << 2));
      const x0 = load<f32>(rowIn + (<usize>x << 2));
      const xp1 = load<f32>(rowIn + (<usize>(x + 1) << 2));
      const xp2 = load<f32>(rowIn + (<usize>(x + 2) << 2));
      const val = (xm2 + xp2 + 4.0 * (xm1 + xp1) + 6.0 * x0) * (1.0 / 16.0);
      store<f32>(rowOut + (<usize>x << 2), val);
    }

    // Interior SIMD4 loop
    let x: i32 = 2;
    const simdLimit = srcW - 5;
    for (; x <= simdLimit; x += 4) {
      const off = <usize>x << 2;
      const vm2 = v128.load(rowIn + off - 8);
      const vm1 = v128.load(rowIn + off - 4);
      const v0 = v128.load(rowIn + off);
      const vp1 = v128.load(rowIn + off + 4);
      const vp2 = v128.load(rowIn + off + 8);
      const sumOuter = f32x4.add(vm2, vp2);
      const sumMid = f32x4.mul(w4, f32x4.add(vm1, vp1));
      const sumCenter = f32x4.mul(w6, v0);
      const res = f32x4.mul(inv16, f32x4.add(sumOuter, f32x4.add(sumMid, sumCenter)));
      v128.store(rowOut + off, res);
    }

    // Tail + right border
    for (; x < srcW; x++) {
      const xm2 = load<f32>(rowIn + (<usize>clampI32(x - 2, 0, srcW - 1) << 2));
      const xm1 = load<f32>(rowIn + (<usize>clampI32(x - 1, 0, srcW - 1) << 2));
      const x0 = load<f32>(rowIn + (<usize>x << 2));
      const xp1 = load<f32>(rowIn + (<usize>clampI32(x + 1, 0, srcW - 1) << 2));
      const xp2 = load<f32>(rowIn + (<usize>clampI32(x + 2, 0, srcW - 1) << 2));
      const val = (xm2 + xp2 + 4.0 * (xm1 + xp1) + 6.0 * x0) * (1.0 / 16.0);
      store<f32>(rowOut + (<usize>x << 2), val);
    }
  }

  // Vertical 5-tap blur + 2x decimation
  const strideBytes: usize = <usize>srcW << 2;
  for (let dy: i32 = 0; dy < dstH; dy++) {
    const sy = dy << 1;
    const rM2 = scratchPtr + <usize>clampI32(sy - 2, 0, srcH - 1) * strideBytes;
    const rM1 = scratchPtr + <usize>clampI32(sy - 1, 0, srcH - 1) * strideBytes;
    const r0 = scratchPtr + <usize>sy * strideBytes;
    const rP1 = scratchPtr + <usize>clampI32(sy + 1, 0, srcH - 1) * strideBytes;
    const rP2 = scratchPtr + <usize>clampI32(sy + 2, 0, srcH - 1) * strideBytes;
    const dstRow = dstPtr + (<usize>(dy * dstW) << 2);

    for (let dx: i32 = 0; dx < dstW; dx++) {
      const sxOff = <usize>(dx << 1) << 2;
      const vm2 = load<f32>(rM2 + sxOff);
      const vm1 = load<f32>(rM1 + sxOff);
      const v0 = load<f32>(r0 + sxOff);
      const vp1 = load<f32>(rP1 + sxOff);
      const vp2 = load<f32>(rP2 + sxOff);
      const val = (vm2 + vp2 + 4.0 * (vm1 + vp1) + 6.0 * v0) * (1.0 / 16.0);
      store<f32>(dstRow + (<usize>dx << 2), val);
    }
  }
}

/**
 * Compute central finite-difference spatial gradients Ix, Iy using SIMD128 f32x4.
 */
export function computeGradients(
  imgPtr: usize,
  ixPtr: usize,
  iyPtr: usize,
  w: i32,
  h: i32
): void {
  const half = f32x4.splat(0.5);
  const stride: usize = <usize>w << 2;

  for (let y: i32 = 0; y < h; y++) {
    const ym = clampI32(y - 1, 0, h - 1);
    const yp = clampI32(y + 1, 0, h - 1);
    const row = imgPtr + <usize>y * stride;
    const rowUp = imgPtr + <usize>ym * stride;
    const rowDn = imgPtr + <usize>yp * stride;
    const outX = ixPtr + <usize>y * stride;
    const outY = iyPtr + <usize>y * stride;

    // x = 0
    store<f32>(outX, 0.5 * (load<f32>(row + 4) - load<f32>(row)));
    store<f32>(outY, 0.5 * (load<f32>(rowDn) - load<f32>(rowUp)));

    // Interior SIMD4 loop
    let x: i32 = 1;
    const limit = w - 4;
    for (; x < limit; x += 4) {
      const off = <usize>x << 2;
      const gx = f32x4.mul(half, f32x4.sub(v128.load(row + off + 4), v128.load(row + off - 4)));
      const gy = f32x4.mul(half, f32x4.sub(v128.load(rowDn + off), v128.load(rowUp + off)));
      v128.store(outX + off, gx);
      v128.store(outY + off, gy);
    }

    for (; x < w; x++) {
      const xm = clampI32(x - 1, 0, w - 1);
      const xp = clampI32(x + 1, 0, w - 1);
      const off = <usize>x << 2;
      store<f32>(outX + off, 0.5 * (load<f32>(row + (<usize>xp << 2)) - load<f32>(row + (<usize>xm << 2))));
      store<f32>(outY + off, 0.5 * (load<f32>(rowDn + off) - load<f32>(rowUp + off)));
    }
  }
}

export function buildPyramid(
  pyrPtr: usize,
  scratchPtr: usize
): void {
  for (let lvl: i32 = 0; lvl < LEVELS - 1; lvl++) {
    const w = levelWidth(lvl);
    const h = levelHeight(lvl);
    const src = pyrPtr + (<usize>levelOffsetFloats(lvl) << 2);
    const dst = pyrPtr + (<usize>levelOffsetFloats(lvl + 1) << 2);
    downsampleGaussian(src, dst, scratchPtr, w, h);
  }
}

export function buildPyramidGradients(
  pyrPtr: usize,
  ixPtr: usize,
  iyPtr: usize
): void {
  for (let lvl: i32 = 0; lvl < LEVELS; lvl++) {
    const w = levelWidth(lvl);
    const h = levelHeight(lvl);
    const off = <usize>levelOffsetFloats(lvl) << 2;
    computeGradients(pyrPtr + off, ixPtr + off, iyPtr + off, w, h);
  }
}

@inline
export function sampleBilinear(imgPtr: usize, w: i32, h: i32, x: f32, y: f32): f32 {
  let cx = x;
  let cy = y;
  if (cx < 0.0) cx = 0.0;
  if (cy < 0.0) cy = 0.0;
  const maxX = <f32>(w - 1) - 0.001;
  const maxY = <f32>(h - 1) - 0.001;
  if (cx > maxX) cx = maxX;
  if (cy > maxY) cy = maxY;

  const ix = <i32>Mathf.floor(cx);
  const iy = <i32>Mathf.floor(cy);
  const fx = cx - <f32>ix;
  const fy = cy - <f32>iy;
  const idx0 = iy * w + ix;
  const p00 = load<f32>(imgPtr + (<usize>idx0 << 2));
  const p10 = load<f32>(imgPtr + (<usize>(idx0 + 1) << 2));
  const p01 = load<f32>(imgPtr + (<usize>(idx0 + w) << 2));
  const p11 = load<f32>(imgPtr + (<usize>(idx0 + w + 1) << 2));

  const top = p00 + fx * (p10 - p00);
  const bot = p01 + fx * (p11 - p01);
  return top + fy * (bot - top);
}
