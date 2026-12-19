import {
  GMRES_CS,
  GMRES_G,
  GMRES_H,
  GMRES_SN,
  GMRES_V,
  MAX_KRYLOV,
  VEC_B,
  VEC_P,
  VEC_R,
  VEC_R0,
  VEC_S,
  VEC_T,
  VEC_V,
  VEC_X,
  VEC_Y,
  VEC_Z,
  vecAxpyRelaxed,
  vecDotRelaxed,
  vecNorm2,
} from "./arena";
import { computeRelativeResidual, csrSpmv } from "./csr";
import { applyILU0 } from "./ilu0";
import { applyILUT } from "./ilut";

@inline
function applyPrecond(kind: i32, n: i32, inPtr: usize, outPtr: usize): void {
  if (kind == 0) {
    applyILU0(n, inPtr, outPtr);
  } else {
    applyILUT(n, inPtr, outPtr);
  }
}

/**
 * Right-preconditioned BiCGSTAB solver using ILU(0) (kind=0) or ILUT (kind=1).
 * Writes solution into VEC_X and returns iteration count.
 */
export function solveBiCGSTAB(n: i32, precondKind: i32, maxIters: i32, tol: f64): i32 {
  const bytes = <usize>(n << 3);
  memory.fill(VEC_X, 0, bytes);
  memory.copy(VEC_R, VEC_B, bytes);
  memory.copy(VEC_R0, VEC_R, bytes);
  memory.fill(VEC_P, 0, bytes);
  memory.fill(VEC_V, 0, bytes);

  const bNorm = vecNorm2(VEC_B, n);
  const absTol = tol * (bNorm > 1e-24 ? bNorm : 1.0);

  let rho: f64 = 1.0;
  let alpha: f64 = 1.0;
  let omega: f64 = 1.0;

  for (let iter: i32 = 1; iter <= maxIters; iter++) {
    const rhoNew = vecDotRelaxed(VEC_R0, VEC_R, n);
    if (Math.abs(rhoNew) < 1e-30) return iter;

    const beta = (rhoNew / rho) * (alpha / omega);
    rho = rhoNew;

    // p = r + beta * (p - omega * v)
    for (let i: i32 = 0; i < n; i++) {
      const off = <usize>(i << 3);
      const pv = load<f64>(VEC_P + off);
      const vv = load<f64>(VEC_V + off);
      const rv = load<f64>(VEC_R + off);
      store<f64>(VEC_P + off, rv + beta * (pv - omega * vv));
    }

    // y = M^{-1} p; v = A y
    applyPrecond(precondKind, n, VEC_P, VEC_Z);
    csrSpmv(n, VEC_Z, VEC_V);

    const r0v = vecDotRelaxed(VEC_R0, VEC_V, n);
    if (Math.abs(r0v) < 1e-30) return iter;
    alpha = rho / r0v;

    // s = r - alpha * v
    memory.copy(VEC_S, VEC_R, bytes);
    vecAxpyRelaxed(VEC_S, VEC_V, -alpha, n);

    const sNorm = vecNorm2(VEC_S, n);
    if (sNorm <= absTol) {
      vecAxpyRelaxed(VEC_X, VEC_Z, alpha, n);
      return iter;
    }

    // z2 = M^{-1} s (reuse VEC_Y temporarily? applyPrecond uses VEC_Y internally, so output to VEC_P? No, preserve VEC_P!)
    // Use VEC_R as temp output since VEC_R is overwritten right after!
    applyPrecond(precondKind, n, VEC_S, VEC_R);
    csrSpmv(n, VEC_R, VEC_T);

    const tt = vecDotRelaxed(VEC_T, VEC_T, n);
    const ts = vecDotRelaxed(VEC_T, VEC_S, n);
    omega = tt > 1e-30 ? ts / tt : 0.0;

    // x += alpha * z + omega * z2
    vecAxpyRelaxed(VEC_X, VEC_Z, alpha, n);
    vecAxpyRelaxed(VEC_X, VEC_R, omega, n);

    // r = s - omega * t
    memory.copy(VEC_R, VEC_S, bytes);
    vecAxpyRelaxed(VEC_R, VEC_T, -omega, n);

    const rNorm = vecNorm2(VEC_R, n);
    if (rNorm <= absTol) {
      return iter;
    }
    if (Math.abs(omega) < 1e-30) return iter;
  }

  return maxIters;
}

/**
 * Right-preconditioned restarted GMRES(m) using ILUT preconditioner.
 */
export function solveGMRES(n: i32, precondKind: i32, m: i32, maxRestarts: i32, tol: f64): i32 {
  const kDim = m < MAX_KRYLOV ? m : MAX_KRYLOV;
  const bytes = <usize>(n << 3);
  memory.fill(VEC_X, 0, bytes);

  const bNorm = vecNorm2(VEC_B, n);
  const absTol = tol * (bNorm > 1e-24 ? bNorm : 1.0);
  let totalIters: i32 = 0;

  for (let restart: i32 = 0; restart < maxRestarts; restart++) {
    csrSpmv(n, VEC_X, VEC_T);
    for (let i: i32 = 0; i < n; i++) {
      const off = <usize>(i << 3);
      store<f64>(VEC_R + off, load<f64>(VEC_B + off) - load<f64>(VEC_T + off));
    }
    const beta = vecNorm2(VEC_R, n);
    if (beta <= absTol) break;

    const v0Ptr = GMRES_V;
    const invBeta = 1.0 / beta;
    for (let i: i32 = 0; i < n; i++) {
      store<f64>(v0Ptr + <usize>(i << 3), load<f64>(VEC_R + <usize>(i << 3)) * invBeta);
    }

    memory.fill(GMRES_G, 0, <usize>((kDim + 1) << 3));
    store<f64>(GMRES_G, beta);

    let jUsed: i32 = 0;
    for (let j: i32 = 0; j < kDim; j++) {
      totalIters++;
      const vjPtr = GMRES_V + <usize>(j * n * 8);
      applyPrecond(precondKind, n, vjPtr, VEC_Z);
      csrSpmv(n, VEC_Z, VEC_T);

      // Modified Gram-Schmidt orthogonalization
      for (let i: i32 = 0; i <= j; i++) {
        const viPtr = GMRES_V + <usize>(i * n * 8);
        const hij = vecDotRelaxed(VEC_T, viPtr, n);
        store<f64>(GMRES_H + <usize>((i * kDim + j) << 3), hij);
        vecAxpyRelaxed(VEC_T, viPtr, -hij, n);
      }
      const hNext = vecNorm2(VEC_T, n);
      store<f64>(GMRES_H + <usize>(((j + 1) * kDim + j) << 3), hNext);

      if (hNext > 1e-15) {
        const vNextPtr = GMRES_V + <usize>((j + 1) * n * 8);
        const invH = 1.0 / hNext;
        for (let i: i32 = 0; i < n; i++) {
          store<f64>(vNextPtr + <usize>(i << 3), load<f64>(VEC_T + <usize>(i << 3)) * invH);
        }
      }

      // Apply previous Givens rotations to column j of H
      for (let i: i32 = 0; i < j; i++) {
        const cs = load<f64>(GMRES_CS + <usize>(i << 3));
        const sn = load<f64>(GMRES_SN + <usize>(i << 3));
        const h0Off = GMRES_H + <usize>((i * kDim + j) << 3);
        const h1Off = GMRES_H + <usize>(((i + 1) * kDim + j) << 3);
        const h0 = load<f64>(h0Off);
        const h1 = load<f64>(h1Off);
        store<f64>(h0Off, cs * h0 + sn * h1);
        store<f64>(h1Off, -sn * h0 + cs * h1);
      }

      // Compute new Givens rotation
      const hjOff = GMRES_H + <usize>((j * kDim + j) << 3);
      const hj1Off = GMRES_H + <usize>(((j + 1) * kDim + j) << 3);
      const a = load<f64>(hjOff);
      const b = load<f64>(hj1Off);
      const r = Math.hypot(a, b);
      const cs = r > 1e-30 ? a / r : 1.0;
      const sn = r > 1e-30 ? b / r : 0.0;
      store<f64>(GMRES_CS + <usize>(j << 3), cs);
      store<f64>(GMRES_SN + <usize>(j << 3), sn);
      store<f64>(hjOff, cs * a + sn * b);
      store<f64>(hj1Off, 0.0);

      const gjOff = GMRES_G + <usize>(j << 3);
      const gj1Off = GMRES_G + <usize>((j + 1) << 3);
      const gj = load<f64>(gjOff);
      store<f64>(gjOff, cs * gj);
      store<f64>(gj1Off, -sn * gj);

      jUsed = j + 1;
      if (Math.abs(load<f64>(gj1Off)) <= absTol) break;
    }

    // Back-substitution on upper triangular H[0..jUsed, 0..jUsed]
    for (let i: i32 = jUsed - 1; i >= 0; i--) {
      let s = load<f64>(GMRES_G + <usize>(i << 3));
      for (let col: i32 = i + 1; col < jUsed; col++) {
        s -= load<f64>(GMRES_H + <usize>((i * kDim + col) << 3)) * load<f64>(VEC_Y + <usize>(col << 3));
      }
      const hii = load<f64>(GMRES_H + <usize>((i * kDim + i) << 3));
      store<f64>(VEC_Y + <usize>(i << 3), s / (Math.abs(hii) > 1e-18 ? hii : 1e-18));
    }

    // Accumulate z_lin = sum y[j] * V[j], then x += M^{-1} z_lin
    memory.fill(VEC_T, 0, bytes);
    for (let j: i32 = 0; j < jUsed; j++) {
      const yj = load<f64>(VEC_Y + <usize>(j << 3));
      vecAxpyRelaxed(VEC_T, GMRES_V + <usize>(j * n * 8), yj, n);
    }
    applyPrecond(precondKind, n, VEC_T, VEC_Z);
    vecAxpyRelaxed(VEC_X, VEC_Z, 1.0, n);

    if (computeRelativeResidual(n, VEC_X, VEC_B, VEC_T) <= absTol) break;
  }

  return totalIters;
}
