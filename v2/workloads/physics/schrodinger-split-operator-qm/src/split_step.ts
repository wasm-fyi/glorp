import { computeNorm, fft2d, GRID_BYTES, GRID_LEN, N, simdComplexMul } from "./fft2d";

export function stepSplitOperator(
  psiRe: usize,
  psiIm: usize,
  vRe: usize,
  vIm: usize,
  kRe: usize,
  kIm: usize,
  steps: i32
): void {
  for (let s: i32 = 0; s < steps; s++) {
    // Strang split-step: exp(-iV dt/2) -> FFT -> exp(-iT dt) -> IFFT -> exp(-iV dt/2)
    simdComplexMul(psiRe, psiIm, vRe, vIm);
    fft2d(psiRe, psiIm, false);
    simdComplexMul(psiRe, psiIm, kRe, kIm);
    fft2d(psiRe, psiIm, true);
    simdComplexMul(psiRe, psiIm, vRe, vIm);
  }
}

export function regionProbability(
  psiRe: usize,
  psiIm: usize,
  ixStart: i32,
  ixEnd: i32
): f32 {
  let sum: f32 = 0.0;
  for (let iy: i32 = 0; iy < N; iy++) {
    for (let ix: i32 = ixStart; ix < ixEnd; ix++) {
      const off = <usize>((iy * N + ix) * 4);
      const r = load<f32>(psiRe + off);
      const m = load<f32>(psiIm + off);
      sum += r * r + m * m;
    }
  }
  return sum;
}

export function hashWavefunction(psiRe: usize, psiIm: usize, seed: u64): u64 {
  let h: u64 = seed;
  for (let i: usize = 0; i < GRID_BYTES; i += 16) {
    const vr = f32x4.mul(v128.load(psiRe + i), f32x4.splat(32768.0));
    const vi = f32x4.mul(v128.load(psiIm + i), f32x4.splat(32768.0));
    const qr = i32x4.trunc_sat_f32x4_s(vr);
    const qi = i32x4.trunc_sat_f32x4_s(vi);
    // Exercise sign-extension (<i64>i32) in FNV mixing
    const r0: i64 = <i64>i32x4.extract_lane(qr, 0);
    const m0: i64 = <i64>i32x4.extract_lane(qi, 0);
    const r1: i64 = <i64>i32x4.extract_lane(qr, 1);
    const m1: i64 = <i64>i32x4.extract_lane(qi, 1);
    const r2: i64 = <i64>i32x4.extract_lane(qr, 2);
    const m2: i64 = <i64>i32x4.extract_lane(qi, 2);
    const r3: i64 = <i64>i32x4.extract_lane(qr, 3);
    const m3: i64 = <i64>i32x4.extract_lane(qi, 3);
    h ^= (<u64>r0 << 32) ^ (<u64>m0 & 0xffffffff);
    h *= 1099511628211;
    h ^= (<u64>r1 << 32) ^ (<u64>m1 & 0xffffffff);
    h *= 1099511628211;
    h ^= (<u64>r2 << 32) ^ (<u64>m2 & 0xffffffff);
    h *= 1099511628211;
    h ^= (<u64>r3 << 32) ^ (<u64>m3 & 0xffffffff);
    h *= 1099511628211;
  }
  return h;
}

export function checkUnitaryNorm(psiRe: usize, psiIm: usize): bool {
  const norm = computeNorm(psiRe, psiIm);
  return Mathf.abs(norm - 1.0) < 0.005;
}
