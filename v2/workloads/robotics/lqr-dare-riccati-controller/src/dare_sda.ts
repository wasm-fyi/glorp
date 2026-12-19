import {
  MAT_BYTES,
  matCopy,
  matGet,
  matIdentity,
  matMulSimd,
  matSet,
  matTranspose,
  matZero,
  solveLinearMultiRhs,
} from "./linalg_simd";

// Static workspace matrices for Structure-Preserving Doubling Algorithm (SDA) DARE solver
const A_K: usize = memory.data(MAT_BYTES);
const A_KT: usize = memory.data(MAT_BYTES);
const G_K: usize = memory.data(MAT_BYTES);
const H_K: usize = memory.data(MAT_BYTES);
const W_MAT: usize = memory.data(MAT_BYTES);
const WT_MAT: usize = memory.data(MAT_BYTES);
const V1: usize = memory.data(MAT_BYTES);
const V2: usize = memory.data(MAT_BYTES);
const TMP1: usize = memory.data(MAT_BYTES);
const TMP2: usize = memory.data(MAT_BYTES);
const BT: usize = memory.data(MAT_BYTES);
const R_INV_BT: usize = memory.data(MAT_BYTES);
const AT: usize = memory.data(MAT_BYTES);
const PA: usize = memory.data(MAT_BYTES);
const PB: usize = memory.data(MAT_BYTES);
const S_MAT: usize = memory.data(MAT_BYTES);
const BT_PA: usize = memory.data(MAT_BYTES);
const AT_PA: usize = memory.data(MAT_BYTES);
const AT_PB_K: usize = memory.data(MAT_BYTES);

export class DareResult {
  converged: bool = false;
  iters: i32 = 0;
  residual: f64 = 1e30;
}

/**
 * Solves Discrete Algebraic Riccati Equation:
 *   P = Q + A^T P A - A^T P B (R + B^T P B)^-1 B^T P A
 * via Chu-Fan-Lin Structure-Preserving Doubling Algorithm (SDA),
 * then computes optimal feedback gain K = (R + B^T P B)^-1 B^T P A.
 */
export function solveDareSDA(
  A: usize,
  B: usize,
  Q: usize,
  R: usize,
  P_out: usize,
  K_out: usize,
  n: i32,
  m: i32
): DareResult {
  const res = new DareResult();

  // Compute G_0 = B * R^-1 * B^T
  matTranspose(B, BT, n, m);
  matCopy(R_INV_BT, BT);
  if (!solveLinearMultiRhs(R, R_INV_BT, m, n)) {
    return res;
  }
  matMulSimd(B, R_INV_BT, G_K, n, m, n);

  matCopy(A_K, A);
  matCopy(H_K, Q);

  for (let iter: i32 = 0; iter < 24; iter++) {
    res.iters = iter + 1;

    // W = I + G_k * H_k
    matMulSimd(G_K, H_K, W_MAT, n, n, n);
    for (let i: i32 = 0; i < n; i++) {
      matSet(W_MAT, i, i, matGet(W_MAT, i, i) + 1.0);
    }

    // Solve W * V1 = A_k and W * V2 = G_k
    matCopy(V1, A_K);
    if (!solveLinearMultiRhs(W_MAT, V1, n, n)) break;
    matCopy(V2, G_K);
    if (!solveLinearMultiRhs(W_MAT, V2, n, n)) break;

    matTranspose(A_K, A_KT, n, n);

    // H_next = H_k + A_k^T * H_k * V1
    matMulSimd(H_K, V1, TMP1, n, n, n);
    matMulSimd(A_KT, TMP1, TMP2, n, n, n);

    let maxDiff: f64 = 0.0;
    for (let i: i32 = 0; i < n; i++) {
      for (let j: i32 = 0; j <= i; j++) {
        const d = 0.5 * (matGet(TMP2, i, j) + matGet(TMP2, j, i));
        const ad = Math.abs(d);
        if (ad > maxDiff) maxDiff = ad;
        const hn = matGet(H_K, i, j) + d;
        matSet(H_K, i, j, hn);
        matSet(H_K, j, i, hn);
      }
    }

    // G_next = G_k + A_k * V2 * A_k^T
    matMulSimd(V2, A_KT, TMP1, n, n, n);
    matMulSimd(A_K, TMP1, TMP2, n, n, n);
    for (let i: i32 = 0; i < n; i++) {
      for (let j: i32 = 0; j <= i; j++) {
        const gn = matGet(G_K, i, j) + 0.5 * (matGet(TMP2, i, j) + matGet(TMP2, j, i));
        matSet(G_K, i, j, gn);
        matSet(G_K, j, i, gn);
      }
    }

    // A_next = A_k * V1
    matMulSimd(A_K, V1, TMP1, n, n, n);
    matCopy(A_K, TMP1);

    if (maxDiff < 1e-11 && iter >= 2) {
      res.converged = true;
      break;
    }
  }

  matCopy(P_out, H_K);

  // Compute K = (R + B^T * P * B)^-1 * B^T * P * A
  matMulSimd(P_out, A, PA, n, n, n);
  matMulSimd(P_out, B, PB, n, n, m);
  matTranspose(B, BT, n, m);

  matMulSimd(BT, PB, S_MAT, m, n, m);
  for (let i: i32 = 0; i < m; i++) {
    for (let j: i32 = 0; j < m; j++) {
      matSet(S_MAT, i, j, matGet(S_MAT, i, j) + matGet(R, i, j));
    }
  }

  matMulSimd(BT, PA, BT_PA, m, n, n);
  matCopy(K_out, BT_PA);
  if (!solveLinearMultiRhs(S_MAT, K_out, m, n)) {
    res.converged = false;
    return res;
  }

  // Verify exact DARE algebraic residual || P - (Q + A^T P A - A^T P B K) ||_max
  matTranspose(A, AT, n, n);
  matMulSimd(AT, PA, AT_PA, n, n, n);
  matMulSimd(AT, PB, TMP1, n, n, m);
  matMulSimd(TMP1, K_out, AT_PB_K, n, m, n);

  let maxRes: f64 = 0.0;
  let maxP: f64 = 1.0;
  for (let i: i32 = 0; i < n; i++) {
    for (let j: i32 = 0; j < n; j++) {
      const pij = matGet(P_out, i, j);
      if (Math.abs(pij) > maxP) maxP = Math.abs(pij);
      const rhs = matGet(Q, i, j) + matGet(AT_PA, i, j) - matGet(AT_PB_K, i, j);
      const err = Math.abs(pij - rhs);
      if (err > maxRes) maxRes = err;
    }
  }
  res.residual = maxRes / maxP;
  if (res.residual < 1e-8) {
    res.converged = true;
  } else {
    res.converged = false;
  }
  return res;
}

// Discretizes continuous (Ac, Bc) with ZOH via 4th-order Taylor matrix exponential
const Z_A2: usize = memory.data(MAT_BYTES);
const Z_A3: usize = memory.data(MAT_BYTES);
const Z_A4: usize = memory.data(MAT_BYTES);
const Z_PSI: usize = memory.data(MAT_BYTES);

export function discretizePlantZOH(
  Ac: usize,
  Bc: usize,
  Ad: usize,
  Bd: usize,
  n: i32,
  m: i32,
  dt: f64
): void {
  matMulSimd(Ac, Ac, Z_A2, n, n, n);
  matMulSimd(Z_A2, Ac, Z_A3, n, n, n);
  matMulSimd(Z_A3, Ac, Z_A4, n, n, n);

  const dt2 = dt * dt * 0.5;
  const dt3 = dt * dt * dt / 6.0;
  const dt4 = dt * dt * dt * dt / 24.0;

  matIdentity(Ad, n);
  matZero(Z_PSI);
  const p2 = dt * 0.5;
  const p3 = dt * dt / 6.0;
  const p4 = dt * dt * dt / 24.0;

  for (let i: i32 = 0; i < n; i++) {
    matSet(Z_PSI, i, i, dt);
    for (let j: i32 = 0; j < n; j++) {
      const a1 = matGet(Ac, i, j);
      const a2 = matGet(Z_A2, i, j);
      const a3 = matGet(Z_A3, i, j);
      const a4 = matGet(Z_A4, i, j);
      matSet(Ad, i, j, matGet(Ad, i, j) + dt * a1 + dt2 * a2 + dt3 * a3 + dt4 * a4);
      matSet(Z_PSI, i, j, matGet(Z_PSI, i, j) + dt * (p2 * a1 + p3 * a2 + p4 * a3));
    }
  }
  matMulSimd(Z_PSI, Bc, Bd, n, n, m);
}
