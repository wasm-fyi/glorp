import { allocF64, arenaMark, arenaRestore, getF64, setF64 } from "./arena";
import {
  matAddScaled,
  matCopy,
  matDiffFrobNorm,
  matFrobNorm,
  matIdentity,
  matInverseAndLogDet,
  matMinusIOneNorm,
  matMul,
  matOneNorm,
  matScale,
  matSolve,
  matZero,
} from "./linalg";

export let lastSqrtCount: i32 = 0;
export let lastDbTotalIters: i32 = 0;

// Scaled Denman-Beavers matrix square root: computes Y = A^{1/2}.
export function matSqrtDenmanBeavers(a: usize, outSqrt: usize, n: i32): i32 {
  const mark = arenaMark();
  const y = allocF64(n * n);
  const z = allocF64(n * n);
  const yInv = allocF64(n * n);
  const zInv = allocF64(n * n);
  const yNext = allocF64(n * n);
  const zNext = allocF64(n * n);

  matCopy(y, a, n);
  matIdentity(z, n);

  let iters: i32 = 0;
  const nf = <f64>n;
  for (let k: i32 = 0; k < 28; k++) {
    iters = k + 1;
    const ldY = matInverseAndLogDet(y, yInv, n);
    const ldZ = matInverseAndLogDet(z, zInv, n);
    if (ldY < -1.0e200 || ldZ < -1.0e200) {
      break;
    }

    // Determinant scaling: mu = |det(Y)*det(Z)|^{-1/(2n)} = exp(-(ldY + ldZ) / (2n))
    const mu = Math.exp(-(ldY + ldZ) / (2.0 * nf));
    const invMu = 1.0 / mu;

    matAddScaled(yNext, y, 0.5 * mu, zInv, 0.5 * invMu, n);
    matAddScaled(zNext, z, 0.5 * mu, yInv, 0.5 * invMu, n);

    const diff = matDiffFrobNorm(yNext, y, n);
    const nrm = matFrobNorm(yNext, n);
    matCopy(y, yNext, n);
    matCopy(z, zNext, n);

    if (diff <= 1.0e-13 * (nrm > 1.0 ? nrm : 1.0)) {
      break;
    }
  }

  matCopy(outSqrt, y, n);
  arenaRestore(mark);
  return iters;
}

// 7-point Gauss-Legendre quadrature on [0, 1] for [7/7] diagonal Pade log(I + X).
const GL7_NODES: StaticArray<f64> = [
  0.02544604382862070,
  0.12923440720030271,
  0.29707742431130135,
  0.50000000000000000,
  0.70292257568869865,
  0.87076559279969712,
  0.97455395617137930,
];

const GL7_WEIGHTS: StaticArray<f64> = [
  0.06474248308443457,
  0.13985269574463760,
  0.19091502525255913,
  0.20897959183673470,
  0.19091502525255913,
  0.13985269574463849,
  0.06474248308443457,
];

// Inverse scaling-and-squaring [7/7] Pade matrix logarithm log(A).
export function matLogPade(a: usize, outLog: usize, n: i32, theta: f64): bool {
  const mark = arenaMark();
  const cur = allocF64(n * n);
  const next = allocF64(n * n);
  const x = allocF64(n * n);
  const sys = allocF64(n * n);
  const z = allocF64(n * n);

  matCopy(cur, a, n);
  let s: i32 = 0;
  let dbIters: i32 = 0;

  while (matMinusIOneNorm(cur, n) > theta && s < 24) {
    dbIters += matSqrtDenmanBeavers(cur, next, n);
    matCopy(cur, next, n);
    s += 1;
  }

  lastSqrtCount = s;
  lastDbTotalIters = dbIters;

  // X = cur - I
  matCopy(x, cur, n);
  for (let i: i32 = 0; i < n; i++) {
    setF64(x, i * n + i, getF64(x, i * n + i) - 1.0);
  }

  matZero(outLog, n);
  const scalePow = Math.pow(2.0, <f64>s);

  for (let q: i32 = 0; q < 7; q++) {
    const t = unchecked(GL7_NODES[q]);
    const w = unchecked(GL7_WEIGHTS[q]);

    // sys = I + t * X
    matScale(sys, x, t, n);
    for (let i: i32 = 0; i < n; i++) {
      setF64(sys, i * n + i, getF64(sys, i * n + i) + 1.0);
    }

    if (!matSolve(sys, x, z, n)) {
      arenaRestore(mark);
      return false;
    }
    matAddScaled(outLog, outLog, 1.0, z, w * scalePow, n);
  }

  arenaRestore(mark);
  return true;
}

// Higham (2005) scaling-and-squaring [6/6] Pade matrix exponential exp(A) for round-trip checks.
export function matExpPade6(a: usize, outExp: usize, n: i32): bool {
  const mark = arenaMark();
  const b1 = allocF64(n * n);
  const b2 = allocF64(n * n);
  const b4 = allocF64(n * n);
  const b6 = allocF64(n * n);
  const u = allocF64(n * n);
  const v = allocF64(n * n);
  const tmp = allocF64(n * n);
  const num = allocF64(n * n);
  const den = allocF64(n * n);

  const theta6: f64 = 0.25;
  const nrm = matOneNorm(a, n);
  let s: i32 = 0;
  if (nrm > theta6) {
    s = <i32>Math.ceil(Math.log2(nrm / theta6));
    if (s < 0) s = 0;
  }
  const scale = Math.pow(2.0, -(<f64>s));
  matScale(b1, a, scale, n);
  matMul(b2, b1, b1, n);
  matMul(b4, b2, b2, n);
  matMul(b6, b4, b2, n);

  // [6/6] Pade coefficients for exp(x):
  // b = [665280, 332640, 75600, 10080, 840, 42, 1]
  // U = B * (b5*B4 + b3*B2 + b1*I) -> scaled by 1:
  const c0: f64 = 665280.0;
  const c1: f64 = 332640.0;
  const c2: f64 = 75600.0;
  const c3: f64 = 10080.0;
  const c4: f64 = 840.0;
  const c5: f64 = 42.0;
  const c6: f64 = 1.0;

  // tmp = c5*B4 + c3*B2 + c1*I
  matAddScaled(tmp, b4, c5, b2, c3, n);
  for (let i: i32 = 0; i < n; i++) {
    setF64(tmp, i * n + i, getF64(tmp, i * n + i) + c1);
  }
  matMul(u, b1, tmp, n);

  // V = c6*B6 + c4*B4 + c2*B2 + c0*I
  matAddScaled(v, b6, c6, b4, c4, n);
  matAddScaled(v, v, 1.0, b2, c2, n);
  for (let i: i32 = 0; i < n; i++) {
    setF64(v, i * n + i, getF64(v, i * n + i) + c0);
  }

  // (V - U) * R = (V + U)
  matAddScaled(num, v, 1.0, u, 1.0, n);
  matAddScaled(den, v, 1.0, u, -1.0, n);
  if (!matSolve(den, num, outExp, n)) {
    arenaRestore(mark);
    return false;
  }

  for (let k: i32 = 0; k < s; k++) {
    matMul(tmp, outExp, outExp, n);
    matCopy(outExp, tmp, n);
  }

  arenaRestore(mark);
  return true;
}
