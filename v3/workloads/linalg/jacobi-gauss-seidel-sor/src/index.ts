import "./abort";
import {
  U2D_PTR,
  U3D_PTR,
  CSR_X_PTR,
  initPoisson2D,
  residual2D,
  sweepWeightedJacobi2D,
  sweepForwardBackwardGS2D,
  sweepRedBlackSOR2D,
  initPoisson3D,
  residual3D,
  sweepRedBlackSOR3D,
  initAnisotropicCSR,
  csrResidual,
  csrSweepJacobi,
  csrSweepGaussSeidel,
} from "./relaxation";

@inline
function mix64(h: u64, x: u64): u64 {
  let z = h ^ x;
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
  return z ^ (z >> 31);
}

@inline
function quantizeF64(v: f64, scale: f64): u64 {
  return <u64>(<i64>Math.round(v * scale));
}

/**
 * Pure, idempotent benchmark comparing stationary relaxation convergence rates:
 * 1) 32x32 2D Poisson: Weighted Jacobi (omega=0.8), Forward-Backward Gauss-Seidel,
 *    and Red-Black SOR (optimal omega = 2 / (1 + sin(pi / 33))).
 * 2) 12x12x12 3D Poisson: Red-Black SOR (omega = 1.62).
 * 3) 24x24 Anisotropic CSR system: Damped Jacobi vs SOR (omega = 1.45).
 */
export function benchmark(): u64 {
  let h: u64 = 0xCBF29CE484222325;
  const n2 = 32;
  const stride2 = n2 + 2;
  const omegaOpt2D = 2.0 / (1.0 + Math.sin(Math.PI / <f64>(n2 + 1)));

  // 1a. Weighted Jacobi (2D)
  initPoisson2D(n2);
  const r0Jac = residual2D(n2);
  for (let it: i32 = 0; it < 60; it++) {
    sweepWeightedJacobi2D(n2, 0.8);
  }
  const rEndJac = residual2D(n2);
  if (!(rEndJac < r0Jac)) unreachable();
  h = mix64(h, quantizeF64(rEndJac / r0Jac, 1e9));
  for (let p: i32 = 0; p < stride2 * stride2; p += 13) {
    h = mix64(h, quantizeF64(load<f64>(U2D_PTR + (<usize>p << 3)), 1e7));
  }

  // 1b. Symmetric Forward-Backward Gauss-Seidel (2D, 30 SSOR pairs = 60 half-sweeps)
  initPoisson2D(n2);
  const r0GS = residual2D(n2);
  for (let it: i32 = 0; it < 30; it++) {
    sweepForwardBackwardGS2D(n2);
  }
  const rEndGS = residual2D(n2);
  if (!(rEndGS < rEndJac)) unreachable();
  h = mix64(h, quantizeF64(rEndGS / r0GS, 1e9));
  for (let p: i32 = 0; p < stride2 * stride2; p += 13) {
    h = mix64(h, quantizeF64(load<f64>(U2D_PTR + (<usize>p << 3)), 1e7));
  }

  // 1c. Red-Black SOR (2D, optimal omega)
  initPoisson2D(n2);
  const r0SOR = residual2D(n2);
  for (let it: i32 = 0; it < 60; it++) {
    sweepRedBlackSOR2D(n2, omegaOpt2D);
  }
  const rEndSOR = residual2D(n2);
  if (!(rEndSOR < rEndGS)) unreachable();
  h = mix64(h, quantizeF64(rEndSOR / r0SOR, 1e11));
  for (let p: i32 = 0; p < stride2 * stride2; p += 13) {
    h = mix64(h, quantizeF64(load<f64>(U2D_PTR + (<usize>p << 3)), 1e7));
  }

  // 2. 3D Poisson Red-Black SOR (12x12x12 interior)
  const n3 = 12;
  const s3 = n3 + 2;
  initPoisson3D(n3);
  const r0_3d = residual3D(n3);
  for (let it: i32 = 0; it < 35; it++) {
    sweepRedBlackSOR3D(n3, 1.62);
  }
  const rEnd_3d = residual3D(n3);
  if (!(rEnd_3d < r0_3d * 0.05)) unreachable();
  h = mix64(h, quantizeF64(rEnd_3d / r0_3d, 1e9));
  for (let p: i32 = 0; p < s3 * s3 * s3; p += 19) {
    h = mix64(h, quantizeF64(load<f64>(U3D_PTR + (<usize>p << 3)), 1e7));
  }

  // 3. Anisotropic CSR matrix relaxation (24x24 = 576 rows)
  const rows = initAnisotropicCSR(24, 24);
  const r0CsrJ = csrResidual(rows);
  for (let it: i32 = 0; it < 40; it++) {
    csrSweepJacobi(rows, 0.75);
  }
  const rEndCsrJ = csrResidual(rows);
  if (!(rEndCsrJ < r0CsrJ)) unreachable();

  initAnisotropicCSR(24, 24);
  for (let it: i32 = 0; it < 40; it++) {
    csrSweepGaussSeidel(rows, 1.45);
  }
  const rEndCsrSor = csrResidual(rows);
  if (!(rEndCsrSor < rEndCsrJ)) unreachable();

  h = mix64(h, quantizeF64(rEndCsrSor, 1e9));
  for (let r: i32 = 0; r < rows; r += 7) {
    h = mix64(h, quantizeF64(load<f64>(CSR_X_PTR + (<usize>r << 3)), 1e7));
  }

  return h;
}
