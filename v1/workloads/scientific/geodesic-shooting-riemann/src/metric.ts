import { getF64, setF64 } from "./mem";

// 2D Metric Tensor Grid over [-3.0, 3.0]^2 using bicubic Catmull-Rom interpolation
export const GRID_N: i32 = 33;
export const GRID_MIN: f64 = -3.0;
export const GRID_MAX: f64 = 3.0;
export const GRID_H: f64 = (GRID_MAX - GRID_MIN) / <f64>(GRID_N - 1);

// Store symmetric 2x2 metric components [g00, g01, g11] at each grid vertex
export const gridG00: usize = memory.data(GRID_N * GRID_N * 8);
export const gridG01: usize = memory.data(GRID_N * GRID_N * 8);
export const gridG11: usize = memory.data(GRID_N * GRID_N * 8);

// Manifold IDs:
// 0: Flat Euclidean 2D (for exact invariant check)
// 1: 2D Metric Tensor Grid (warped surface + anisotropic field)
// 2: 3D Curved Riemannian Manifold (conformal + shear SPD metric)
export function initMetricGrid(): void {
  for (let iy: i32 = 0; iy < GRID_N; iy++) {
    const y: f64 = GRID_MIN + <f64>iy * GRID_H;
    for (let ix: i32 = 0; ix < GRID_N; ix++) {
      const x: f64 = GRID_MIN + <f64>ix * GRID_H;
      const r2: f64 = x * x + y * y;
      const e: f64 = 0.85 * Math.exp(-0.75 * r2);
      // Surface z(x,y) = 0.85*exp(-0.75*(x^2+y^2)) + 0.25*sin(0.9*x)*cos(0.9*y)
      const dzdx: f64 = -1.5 * x * e + 0.225 * Math.cos(0.9 * x) * Math.cos(0.9 * y);
      const dzdy: f64 = -1.5 * y * e - 0.225 * Math.sin(0.9 * x) * Math.sin(0.9 * y);
      // Induced metric + mild anisotropic tensor
      const aniso: f64 = 0.12 * Math.sin(0.5 * x - 0.4 * y);
      const g00: f64 = 1.0 + dzdx * dzdx + 0.15 * (1.0 + Math.cos(0.7 * y));
      const g01: f64 = dzdx * dzdy + aniso;
      const g11: f64 = 1.0 + dzdy * dzdy + 0.15 * (1.0 + Math.sin(0.7 * x));
      const idx: i32 = iy * GRID_N + ix;
      setF64(gridG00, idx, g00);
      setF64(gridG01, idx, g01);
      setF64(gridG11, idx, g11);
    }
  }
}

// Uniform cubic B-spline evaluation: C^2 continuous everywhere and preserves SPD!
@inline
function cubicBSpline(p0: f64, p1: f64, p2: f64, p3: f64, t: f64): f64 {
  const u: f64 = 1.0 - t;
  const t2: f64 = t * t;
  const t3: f64 = t2 * t;
  const w0: f64 = (u * u * u) / 6.0;
  const w1: f64 = (3.0 * t3 - 6.0 * t2 + 4.0) / 6.0;
  const w2: f64 = (-3.0 * t3 + 3.0 * t2 + 3.0 * t + 1.0) / 6.0;
  const w3: f64 = t3 / 6.0;
  return w0 * p0 + w1 * p1 + w2 * p2 + w3 * p3;
}

@inline
function clampIdx(i: i32): i32 {
  if (i < 0) return 0;
  if (i >= GRID_N) return GRID_N - 1;
  return i;
}

function sampleGridField(buf: usize, x: f64, y: f64): f64 {
  let fx: f64 = (x - GRID_MIN) / GRID_H;
  let fy: f64 = (y - GRID_MIN) / GRID_H;
  if (fx < 0.0) fx = 0.0;
  if (fx > <f64>(GRID_N - 1) - 1e-9) fx = <f64>(GRID_N - 1) - 1e-9;
  if (fy < 0.0) fy = 0.0;
  if (fy > <f64>(GRID_N - 1) - 1e-9) fy = <f64>(GRID_N - 1) - 1e-9;

  const ix: i32 = <i32>Math.floor(fx);
  const iy: i32 = <i32>Math.floor(fy);
  const tx: f64 = fx - <f64>ix;
  const ty: f64 = fy - <f64>iy;

  let r0: f64 = 0.0;
  let r1: f64 = 0.0;
  let r2: f64 = 0.0;
  let r3: f64 = 0.0;

  for (let dy: i32 = -1; dy <= 2; dy++) {
    const yy: i32 = clampIdx(iy + dy);
    const rowOff: i32 = yy * GRID_N;
    const v0: f64 = getF64(buf, rowOff + clampIdx(ix - 1));
    const v1: f64 = getF64(buf, rowOff + clampIdx(ix));
    const v2: f64 = getF64(buf, rowOff + clampIdx(ix + 1));
    const v3: f64 = getF64(buf, rowOff + clampIdx(ix + 2));
    const val: f64 = cubicBSpline(v0, v1, v2, v3, tx);
    if (dy == -1) r0 = val;
    else if (dy == 0) r1 = val;
    else if (dy == 1) r2 = val;
    else r3 = val;
  }
  return cubicBSpline(r0, r1, r2, r3, ty);
}

// Evaluate symmetric d x d metric tensor g(x) stored in flat outG[d*d]
export function evalMetric(manifold: i32, dim: i32, xBuf: usize, outG: usize): void {
  const x: f64 = getF64(xBuf, 0);
  const y: f64 = getF64(xBuf, 1);

  if (manifold == 0) {
    for (let i: i32 = 0; i < dim * dim; i++) setF64(outG, i, 0.0);
    for (let i: i32 = 0; i < dim; i++) setF64(outG, i * dim + i, 1.0);
    return;
  }

  if (manifold == 1) {
    const g00: f64 = sampleGridField(gridG00, x, y);
    const g01: f64 = sampleGridField(gridG01, x, y);
    const g11: f64 = sampleGridField(gridG11, x, y);
    setF64(outG, 0, g00);
    setF64(outG, 1, g01);
    setF64(outG, 2, g01);
    setF64(outG, 3, g11);
    return;
  }

  // manifold == 2: 3D curved Riemannian manifold
  const z: f64 = getF64(xBuf, 2);
  const r2: f64 = x * x + y * y + z * z;
  const phi: f64 = 1.0 + 0.45 * Math.exp(-0.5 * r2) + 0.12 * Math.sin(x) * Math.cos(y);
  const phi2: f64 = phi * phi;
  const s01: f64 = 0.14 * Math.sin(0.8 * (x + y)) * Math.exp(-0.25 * z * z);
  const s02: f64 = 0.11 * Math.cos(0.7 * (x - z)) * Math.exp(-0.25 * y * y);
  const s12: f64 = 0.13 * Math.sin(0.6 * (y - z)) * Math.exp(-0.25 * x * x);

  setF64(outG, 0, phi2 + 0.18 * x * x / (1.0 + r2));
  setF64(outG, 1, s01);
  setF64(outG, 2, s02);
  setF64(outG, 3, s01);
  setF64(outG, 4, phi2 + 0.18 * y * y / (1.0 + r2));
  setF64(outG, 5, s12);
  setF64(outG, 6, s02);
  setF64(outG, 7, s12);
  setF64(outG, 8, phi2 + 0.18 * z * z / (1.0 + r2));
}

export function invertMetric(dim: i32, g: usize, gInv: usize): bool {
  if (dim == 2) {
    const a: f64 = getF64(g, 0);
    const b: f64 = getF64(g, 1);
    const d: f64 = getF64(g, 3);
    const det: f64 = a * d - b * b;
    if (det <= 1e-12 || a <= 0.0) return false;
    const invDet: f64 = 1.0 / det;
    setF64(gInv, 0, d * invDet);
    setF64(gInv, 1, -b * invDet);
    setF64(gInv, 2, -b * invDet);
    setF64(gInv, 3, a * invDet);
    return true;
  }

  // 3x3 cofactor inverse
  const a00: f64 = getF64(g, 0);
  const a01: f64 = getF64(g, 1);
  const a02: f64 = getF64(g, 2);
  const a10: f64 = getF64(g, 3);
  const a11: f64 = getF64(g, 4);
  const a12: f64 = getF64(g, 5);
  const a20: f64 = getF64(g, 6);
  const a21: f64 = getF64(g, 7);
  const a22: f64 = getF64(g, 8);

  const c00: f64 = a11 * a22 - a12 * a21;
  const c01: f64 = -(a10 * a22 - a12 * a20);
  const c02: f64 = a10 * a21 - a11 * a20;
  const det: f64 = a00 * c00 + a01 * c01 + a02 * c02;
  if (det <= 1e-12 || a00 <= 0.0) return false;

  const invDet: f64 = 1.0 / det;
  setF64(gInv, 0, c00 * invDet);
  setF64(gInv, 1, (-(a01 * a22 - a02 * a21)) * invDet);
  setF64(gInv, 2, (a01 * a12 - a02 * a11) * invDet);
  setF64(gInv, 3, c01 * invDet);
  setF64(gInv, 4, (a00 * a22 - a02 * a20) * invDet);
  setF64(gInv, 5, (-(a00 * a12 - a02 * a10)) * invDet);
  setF64(gInv, 6, c02 * invDet);
  setF64(gInv, 7, (-(a00 * a21 - a01 * a20)) * invDet);
  setF64(gInv, 8, (a00 * a11 - a01 * a10) * invDet);
  return true;
}

export function metricNormSq(manifold: i32, dim: i32, xBuf: usize, vBuf: usize, tmpG: usize): f64 {
  evalMetric(manifold, dim, xBuf, tmpG);
  let sum: f64 = 0.0;
  for (let i: i32 = 0; i < dim; i++) {
    const vi: f64 = getF64(vBuf, i);
    for (let j: i32 = 0; j < dim; j++) {
      sum += getF64(tmpG, i * dim + j) * vi * getF64(vBuf, j);
    }
  }
  return sum;
}
