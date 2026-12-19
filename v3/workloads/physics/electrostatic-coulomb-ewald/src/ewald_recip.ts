import {
  CHARGE_PTR,
  COS_KR_PTR,
  FRC_X_PTR,
  FRC_Y_PTR,
  FRC_Z_PTR,
  KENER_PTR,
  KVEC_X_PTR,
  KVEC_Y_PTR,
  KVEC_Z_PTR,
  KWEIGHT_PTR,
  MAX_KVECS,
  POS_X_PTR,
  POS_Y_PTR,
  POS_Z_PTR,
  SIN_KR_PTR,
  loadF64,
  simdRelaxedAxpy,
  simdRelaxedDot,
  storeF64,
} from "./arena";

// Tail-recursive k-shell energy accumulator implemented in src/ewald_tail.wat (uses Wasm 3.0 return_call + relaxed-simd)
@external("env", "ewald_tail_shell_sum")
declare function ewaldTailShellSum(ptr: usize, count: i32, acc: f64): f64;

const TWO_PI: f64 = 6.283185307179586;
const PI: f64 = 3.141592653589793;
const SQRT_PI: f64 = 1.772453850905516;

export class EwaldResult {
  uReal: f64;
  uRecip: f64;
  uSelf: f64;
  uSurf: f64;
  uTotal: f64;
  kCount: i32;
  constructor(
    uReal: f64,
    uRecip: f64,
    uSelf: f64,
    uSurf: f64,
    uTotal: f64,
    kCount: i32
  ) {
    this.uReal = uReal;
    this.uRecip = uRecip;
    this.uSelf = uSelf;
    this.uSurf = uSurf;
    this.uTotal = uTotal;
    this.kCount = kCount;
  }
}

/**
 * Generates half-space reciprocal wavevectors k = 2*pi/L * (nx, ny, nz) with |n|^2 <= nMax^2.
 */
export function buildReciprocalLattice(boxL: f64, nMax: i32, alpha: f64): i32 {
  const kFac = TWO_PI / boxL;
  const vol = boxL * boxL * boxL;
  const inv4a2 = 1.0 / (4.0 * alpha * alpha);
  const prefac = (TWO_PI / vol) * 2.0; // factor 2 for half-sphere (+k, -k) symmetry
  const nMax2 = nMax * nMax;

  let kCount: i32 = 0;
  for (let nx: i32 = 0; nx <= nMax; nx++) {
    const nyStart: i32 = nx == 0 ? 0 : -nMax;
    for (let ny: i32 = nyStart; ny <= nMax; ny++) {
      const nzStart: i32 = nx == 0 && ny == 0 ? 1 : -nMax;
      for (let nz: i32 = nzStart; nz <= nMax; nz++) {
        const n2 = nx * nx + ny * ny + nz * nz;
        if (n2 == 0 || n2 > nMax2) continue;
        if (kCount >= MAX_KVECS) return kCount;

        const kx = kFac * <f64>nx;
        const ky = kFac * <f64>ny;
        const kz = kFac * <f64>nz;
        const k2 = kx * kx + ky * ky + kz * kz;
        const wk = prefac * (Math.exp(-k2 * inv4a2) / k2);

        storeF64(KVEC_X_PTR, kCount, kx);
        storeF64(KVEC_Y_PTR, kCount, ky);
        storeF64(KVEC_Z_PTR, kCount, kz);
        storeF64(KWEIGHT_PTR, kCount, wk);
        kCount++;
      }
    }
  }
  return kCount;
}

/**
 * Evaluates reciprocal-space Fourier sum, self-energy, and dipole surface energy,
 * plus exact reciprocal-space electrostatic forces using relaxed SIMD FMA & tail-call.
 */
export function computeReciprocalAndSelf(
  n: i32,
  boxL: f64,
  alpha: f64,
  kCount: i32,
  uReal: f64
): EwaldResult {
  const vx = f64x2.splat(0.0);
  const _ = vx;

  for (let ki: i32 = 0; ki < kCount; ki++) {
    const kx = loadF64(KVEC_X_PTR, ki);
    const ky = loadF64(KVEC_Y_PTR, ki);
    const kz = loadF64(KVEC_Z_PTR, ki);
    const wk = loadF64(KWEIGHT_PTR, ki);

    for (let i: i32 = 0; i < n; i++) {
      const kr =
        kx * loadF64(POS_X_PTR, i) +
        ky * loadF64(POS_Y_PTR, i) +
        kz * loadF64(POS_Z_PTR, i);
      storeF64(COS_KR_PTR, i, Math.cos(kr));
      storeF64(SIN_KR_PTR, i, Math.sin(kr));
    }

    // Complex structure factor S(k) = sum_j q_j (cos(k.r_j) + i sin(k.r_j)) via relaxed_madd
    const sRe = simdRelaxedDot(CHARGE_PTR, COS_KR_PTR, n);
    const sIm = simdRelaxedDot(CHARGE_PTR, SIN_KR_PTR, n);

    storeF64(KENER_PTR, ki, wk * (sRe * sRe + sIm * sIm));

    // Reciprocal force on ion i:
    // F_i = 2 * wk * q_i * k * (sin(k.r_i)*sRe - cos(k.r_i)*sIm)
    // Wait: uRecip has factor 2 for half-space, so d(wk*(sRe^2+sIm^2))/dr_i =
    // 2 * wk * q_i * k * (-sin(k.r_i)*sRe + cos(k.r_i)*sIm) -> F = -grad
    const cSin = 2.0 * wk * sRe;
    const cCos = -2.0 * wk * sIm;

    // Combine q_i * (cSin * sin - cCos * cos) into COS_KR_PTR scratch for SIMD force axpy
    for (let i: i32 = 0; i < n; i++) {
      const qi = loadF64(CHARGE_PTR, i);
      const val =
        qi *
        (cSin * loadF64(SIN_KR_PTR, i) + cCos * loadF64(COS_KR_PTR, i));
      storeF64(COS_KR_PTR, i, val);
    }

    simdRelaxedAxpy(FRC_X_PTR, kx, COS_KR_PTR, n);
    simdRelaxedAxpy(FRC_Y_PTR, ky, COS_KR_PTR, n);
    simdRelaxedAxpy(FRC_Z_PTR, kz, COS_KR_PTR, n);
  }

  // Sum per-k energy terms via Wasm 3.0 tail-recursive accumulator
  const uRecip = ewaldTailShellSum(KENER_PTR, kCount, 0.0);

  // Self-energy: -(alpha / sqrt(pi)) * sum q_i^2
  const sumQ2 = simdRelaxedDot(CHARGE_PTR, CHARGE_PTR, n);
  const uSelf = -(alpha / SQRT_PI) * sumQ2;

  // Dipole surface term (tinfoil = 0, vacuum sphere = 2*pi/(3V) * |D|^2)
  const dx = simdRelaxedDot(CHARGE_PTR, POS_X_PTR, n);
  const dy = simdRelaxedDot(CHARGE_PTR, POS_Y_PTR, n);
  const dz = simdRelaxedDot(CHARGE_PTR, POS_Z_PTR, n);
  const vol = boxL * boxL * boxL;
  const uSurf = (TWO_PI / (3.0 * vol)) * (dx * dx + dy * dy + dz * dz);

  // Tin-foil periodic boundary energy (standard Madelung reference)
  const uTotal = uReal + uRecip + uSelf;
  return new EwaldResult(uReal, uRecip, uSelf, uSurf, uTotal, kCount);
}
