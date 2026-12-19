import {
  MU1_PTR,
  MU2_PTR,
  PLANE_A_PTR,
  PLANE_B_PTR,
  SCALE_BYTE_OFF,
  SCALE_H,
  SCALE_W,
  SIG12_PTR,
  SIG1_PTR,
  SIG2_PTR,
} from "./constants";
import { downsample2x, gaussianBlur5x5Relaxed } from "./pyramid";

@external("vmaf_mem", "vmaf_store_plane")
declare function vmafStorePlane(bank: i32, byteOff: i32, srcPtr: usize, nbytes: i32): void;

@external("vmaf_mem", "vmaf_load_plane")
declare function vmafLoadPlane(bank: i32, byteOff: i32, dstPtr: usize, nbytes: i32): void;

const SIGMA_NSQ: f32 = 2.0;
const EPS: f32 = 1e-6;

/**
 * Builds 4-scale VIF Gaussian pyramid inside $pyr_mem (bank 0=Ref, 1=Dis).
 */
export function buildVifPyramid(bank: i32, baseSrcPtr: usize): void {
  // Store scale 0 directly
  const n0 = SCALE_W[0] * SCALE_H[0];
  vmafStorePlane(bank, SCALE_BYTE_OFF[0], baseSrcPtr, n0 << 2);

  // Copy to PLANE_A_PTR for iterative blur + 2x decimation
  memory.copy(PLANE_A_PTR, baseSrcPtr, n0 << 2);

  for (let s: i32 = 0; s < 3; s++) {
    const w = SCALE_W[s];
    const h = SCALE_H[s];
    gaussianBlur5x5Relaxed(PLANE_A_PTR, PLANE_B_PTR, w, h);
    downsample2x(PLANE_B_PTR, PLANE_A_PTR, w, h);
    const nextN = SCALE_W[s + 1] * SCALE_H[s + 1];
    vmafStorePlane(bank, SCALE_BYTE_OFF[s + 1], PLANE_A_PTR, nextN << 2);
  }
}

/**
 * Computes VMAF VIF numerator & denominator at scale `s` using relaxed-SIMD
 * local variance/covariance products and Wiener gain clamping.
 */
export function computeVifScale(scale: i32): f64 {
  const w = SCALE_W[scale];
  const h = SCALE_H[scale];
  const n = w * h;
  const nbytes = n << 2;

  vmafLoadPlane(0, SCALE_BYTE_OFF[scale], PLANE_A_PTR, nbytes);
  vmafLoadPlane(1, SCALE_BYTE_OFF[scale], PLANE_B_PTR, nbytes);

  // Local means mu1, mu2
  gaussianBlur5x5Relaxed(PLANE_A_PTR, MU1_PTR, w, h);
  gaussianBlur5x5Relaxed(PLANE_B_PTR, MU2_PTR, w, h);

  // Elementwise products r^2, d^2, r*d in PLANE_A, PLANE_B, SIG12 (temp)
  for (let i: i32 = 0; i < n; i += 4) {
    const off = <usize>(i << 2);
    const vr = v128.load(PLANE_A_PTR + off);
    const vd = v128.load(PLANE_B_PTR + off);
    v128.store(PLANE_A_PTR + off, f32x4.mul(vr, vr));
    v128.store(PLANE_B_PTR + off, f32x4.mul(vd, vd));
    v128.store(SIG12_PTR + off, f32x4.mul(vr, vd));
  }

  gaussianBlur5x5Relaxed(PLANE_A_PTR, SIG1_PTR, w, h);
  gaussianBlur5x5Relaxed(PLANE_B_PTR, SIG2_PTR, w, h);
  // Reuse PLANE_A_PTR for blurred E[R*D]
  gaussianBlur5x5Relaxed(SIG12_PTR, PLANE_A_PTR, w, h);

  let numSum: f64 = 0.0;
  let denSum: f64 = 0.0;
  const log2Inv: f64 = 1.4426950408889634; // 1 / ln(2)

  for (let i: i32 = 0; i < n; i++) {
    const off = <usize>(i << 2);
    const m1 = load<f32>(MU1_PTR + off);
    const m2 = load<f32>(MU2_PTR + off);
    let s1Sq = load<f32>(SIG1_PTR + off) - m1 * m1;
    let s2Sq = load<f32>(SIG2_PTR + off) - m2 * m2;
    let s12 = load<f32>(PLANE_A_PTR + off) - m1 * m2;

    if (s1Sq < 0.0) s1Sq = 0.0;
    if (s2Sq < 0.0) s2Sq = 0.0;

    if (s1Sq < EPS) {
      // Flat region: num += 0, den += 0 (matches libvmaf threshold)
      continue;
    }

    let g = s12 / (s1Sq + EPS);
    let svSq = s2Sq - g * s12;

    if (g < 0.0) {
      g = 0.0;
      svSq = s2Sq;
    }
    if (svSq < EPS) svSq = EPS;

    const den = Math.log(1.0 + <f64>(s1Sq / SIGMA_NSQ)) * log2Inv;
    const num = Math.log(1.0 + <f64>((g * g * s1Sq) / (svSq + SIGMA_NSQ))) * log2Inv;
    numSum += num;
    denSum += den;
  }

  if (denSum < 1e-6) return 1.0;
  const vif = numSum / denSum;
  return vif > 1.0 ? 1.0 : vif;
}
