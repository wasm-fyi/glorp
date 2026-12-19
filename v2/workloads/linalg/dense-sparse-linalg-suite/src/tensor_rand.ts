// Randomized Matrix Compression (Halko-Martinsson-Tropp SVD with Subspace Iteration)
// and 4D Tensor-Train (TT-SVD) Decomposition + Contraction Module.

import {
  arenaAllocF64, arenaRestore, arenaSave,
  getF64, hashF64, hashU64, matMul, matMulTransA, matMulTransB,
  rngNormal, setF64, vecCopy, vecNorm2,
} from "./arena";
import { frobeniusDiff, jacobiSvd, qrThinHouseholder } from "./dense";

// Randomized SVD compression of M (m x n) to target rank k with oversampling p and power iters q.
// Returns hash folding singular values and reconstruction error.
export function runRandomizedSvd(m: i32, n: i32, targetK: i32, oversample: i32, matM: usize, accHash: u64): u64 {
  const l = targetK + oversample;
  const mark = arenaSave();

  const omega = arenaAllocF64(n * l);
  for (let i: i32 = 0; i < n * l; i++) {
    setF64(omega, i, rngNormal());
  }

  const y = arenaAllocF64(m * l);
  const q = arenaAllocF64(m * l);
  const rTmp = arenaAllocF64(l * l);
  const z = arenaAllocF64(n * l);
  const qz = arenaAllocF64(n * l);

  // Stage A: Randomized Range Finder with 1 power iteration
  // Y = M * Omega -> Q = qr(Y)
  matMul(y, matM, omega, m, n, l);
  qrThinHouseholder(y, q, rTmp, m, l);

  // Power iteration: Z = M^T * Q -> Qz = qr(Z) -> Y = M * Qz -> Q = qr(Y)
  matMulTransA(z, matM, q, n, m, l);
  qrThinHouseholder(z, qz, rTmp, n, l);
  matMul(y, matM, qz, m, n, l);
  qrThinHouseholder(y, q, rTmp, m, l);

  // Stage B: Project B = Q^T * M (l x n)
  const b = arenaAllocF64(l * n);
  matMulTransA(b, q, matM, l, m, n);

  // Compute SVD of B^T (n x l, where n >= l) via Jacobi SVD
  const bT = arenaAllocF64(n * l);
  for (let i: i32 = 0; i < l; i++) {
    for (let j: i32 = 0; j < n; j++) {
      setF64(bT, j * l + i, getF64(b, i * n + j));
    }
  }
  const uB = arenaAllocF64(n * l);
  const sB = arenaAllocF64(l);
  const vB = arenaAllocF64(l * l);
  const sweeps = jacobiSvd(bT, uB, sB, vB, n, l, 12);

  // Reconstruct rank-k approximation M_hat = (Q * V_B[:, 0..k]) * diag(S[0..k]) * U_B[:, 0..k]^T
  // First form U_k (m x targetK) = Q (m x l) * V_B_k (l x targetK)
  const vBk = arenaAllocF64(l * targetK);
  for (let i: i32 = 0; i < l; i++) {
    for (let j: i32 = 0; j < targetK; j++) {
      setF64(vBk, i * targetK + j, getF64(vB, i * l + j));
    }
  }
  const uK = arenaAllocF64(m * targetK);
  matMul(uK, q, vBk, m, l, targetK);

  // Scale columns of U_k by S[0..targetK]
  for (let i: i32 = 0; i < m; i++) {
    for (let j: i32 = 0; j < targetK; j++) {
      setF64(uK, i * targetK + j, getF64(uK, i * targetK + j) * getF64(sB, j));
    }
  }

  // Extract U_B_k (n x targetK) and multiply M_hat = U_k_scaled * U_B_k^T
  const uBk = arenaAllocF64(n * targetK);
  for (let i: i32 = 0; i < n; i++) {
    for (let j: i32 = 0; j < targetK; j++) {
      setF64(uBk, i * targetK + j, getF64(uB, i * l + j));
    }
  }
  const mHat = arenaAllocF64(m * n);
  matMulTransB(mHat, uK, uBk, m, targetK, n);

  const fNorm = vecNorm2(matM, m * n);
  const errF = frobeniusDiff(matM, mHat, m * n);
  const relErr = fNorm > 1e-12 ? errF / fNorm : errF;

  let h = hashU64(accHash, <u64>sweeps);
  for (let j: i32 = 0; j < targetK; j++) {
    h = hashF64(h, getF64(sB, j));
  }
  h = hashF64(h, relErr);

  arenaRestore(mark);
  return h;
}

// Helper: truncated thin SVD of general (rows x cols) matrix A -> U_r (rows x r), S_r (r), Vt_r (r x cols)
function truncatedSvdStep(a: usize, rows: i32, cols: i32, maxRank: i32, uOut: usize, sOut: usize, vtOut: usize): i32 {
  const minDim = rows < cols ? rows : cols;
  const r = maxRank < minDim ? maxRank : minDim;
  const mark = arenaSave();

  if (rows >= cols) {
    const uFull = arenaAllocF64(rows * cols);
    const sFull = arenaAllocF64(cols);
    const vFull = arenaAllocF64(cols * cols);
    jacobiSvd(a, uFull, sFull, vFull, rows, cols, 12);

    for (let i: i32 = 0; i < rows; i++) {
      for (let j: i32 = 0; j < r; j++) {
        setF64(uOut, i * r + j, getF64(uFull, i * cols + j));
      }
    }
    for (let j: i32 = 0; j < r; j++) {
      setF64(sOut, j, getF64(sFull, j));
      for (let k: i32 = 0; k < cols; k++) {
        setF64(vtOut, j * cols + k, getF64(vFull, k * cols + j));
      }
    }
  } else {
    // Transpose A (rows x cols) -> A^T (cols x rows), where cols > rows
    const aT = arenaAllocF64(cols * rows);
    for (let i: i32 = 0; i < rows; i++) {
      for (let j: i32 = 0; j < cols; j++) {
        setF64(aT, j * rows + i, getF64(a, i * cols + j));
      }
    }
    const uTFull = arenaAllocF64(cols * rows);
    const sFull = arenaAllocF64(rows);
    const vTFull = arenaAllocF64(rows * rows);
    jacobiSvd(aT, uTFull, sFull, vTFull, cols, rows, 12);

    // A = V_T * diag(S) * U_T^T
    for (let i: i32 = 0; i < rows; i++) {
      for (let j: i32 = 0; j < r; j++) {
        setF64(uOut, i * r + j, getF64(vTFull, i * rows + j));
      }
    }
    for (let j: i32 = 0; j < r; j++) {
      setF64(sOut, j, getF64(sFull, j));
      for (let k: i32 = 0; k < cols; k++) {
        setF64(vtOut, j * cols + k, getF64(uTFull, k * rows + j));
      }
    }
  }

  arenaRestore(mark);
  return r;
}

// 4D Tensor-Train (TT-SVD) decomposition & full contraction error verification
// Tensor shape: (d0, d1, d2, d3) = (6, 6, 6, 6) -> 1296 entries, max TT-rank = 4
export function runTensorTrainSvd(seedVec: usize, seedLen: i32, accHash: u64): u64 {
  const d0: i32 = 6;
  const d1: i32 = 6;
  const d2: i32 = 6;
  const d3: i32 = 6;
  const total: i32 = d0 * d1 * d2 * d3;
  const maxRank: i32 = 4;

  const mark = arenaSave();
  const tensor = arenaAllocF64(total);

  // Synthesize smooth physics-like 4D tensor modulated by upstream AMG-GMRES solution vector
  let idx: i32 = 0;
  for (let i0: i32 = 0; i0 < d0; i0++) {
    const x0 = (<f64>(i0 + 1)) / (<f64>d0);
    for (let i1: i32 = 0; i1 < d1; i1++) {
      const x1 = (<f64>(i1 + 1)) / (<f64>d1);
      for (let i2: i32 = 0; i2 < d2; i2++) {
        const x2 = (<f64>(i2 + 1)) / (<f64>d2);
        for (let i3: i32 = 0; i3 < d3; i3++) {
          const x3 = (<f64>(i3 + 1)) / (<f64>d3);
          const sv = getF64(seedVec, idx % seedLen);
          const denom = 1.0 + 0.8 * x0 + 0.6 * x1 + 0.4 * x2 + 0.2 * x3;
          const val = 1.0 / denom + 0.15 * x0 * x2 - 0.12 * x1 * x3 + 0.05 * sv;
          setF64(tensor, idx++, val);
        }
      }
    }
  }

  // Step 1: Unfold (d0) x (d1*d2*d3) -> G0 (d0 x r1), C1 (r1 x d1*d2*d3)
  const cols1 = d1 * d2 * d3;
  const g0 = arenaAllocF64(d0 * maxRank);
  const s1 = arenaAllocF64(maxRank);
  const vt1 = arenaAllocF64(maxRank * cols1);
  const r1 = truncatedSvdStep(tensor, d0, cols1, maxRank, g0, s1, vt1);

  const c1 = arenaAllocF64(r1 * cols1);
  for (let a: i32 = 0; a < r1; a++) {
    const sv = getF64(s1, a);
    for (let j: i32 = 0; j < cols1; j++) {
      setF64(c1, a * cols1 + j, sv * getF64(vt1, a * cols1 + j));
    }
  }

  // Step 2: Reshape C1 to (r1*d1) x (d2*d3) -> G1 ((r1*d1) x r2), C2 (r2 x d2*d3)
  const rows2 = r1 * d1;
  const cols2 = d2 * d3;
  const g1 = arenaAllocF64(rows2 * maxRank);
  const s2 = arenaAllocF64(maxRank);
  const vt2 = arenaAllocF64(maxRank * cols2);
  const r2 = truncatedSvdStep(c1, rows2, cols2, maxRank, g1, s2, vt2);

  const c2 = arenaAllocF64(r2 * cols2);
  for (let a: i32 = 0; a < r2; a++) {
    const sv = getF64(s2, a);
    for (let j: i32 = 0; j < cols2; j++) {
      setF64(c2, a * cols2 + j, sv * getF64(vt2, a * cols2 + j));
    }
  }

  // Step 3: Reshape C2 to (r2*d2) x (d3) -> G2 ((r2*d2) x r3), G3 (r3 x d3)
  const rows3 = r2 * d2;
  const cols3 = d3;
  const g2 = arenaAllocF64(rows3 * maxRank);
  const s3 = arenaAllocF64(maxRank);
  const vt3 = arenaAllocF64(maxRank * cols3);
  const r3 = truncatedSvdStep(c2, rows3, cols3, maxRank, g2, s3, vt3);

  const g3 = arenaAllocF64(r3 * d3);
  for (let a: i32 = 0; a < r3; a++) {
    const sv = getF64(s3, a);
    for (let j: i32 = 0; j < d3; j++) {
      setF64(g3, a * d3 + j, sv * getF64(vt3, a * d3 + j));
    }
  }

  // Contract TT-cores back: ((G0 * G1) * G2) * G3 -> recon (total)
  const t01 = arenaAllocF64(d0 * d1 * r2);
  for (let i0: i32 = 0; i0 < d0; i0++) {
    for (let i1: i32 = 0; i1 < d1; i1++) {
      for (let b: i32 = 0; b < r2; b++) {
        let sum: f64 = 0.0;
        for (let a: i32 = 0; a < r1; a++) {
          sum += getF64(g0, i0 * r1 + a) * getF64(g1, (a * d1 + i1) * r2 + b);
        }
        setF64(t01, (i0 * d1 + i1) * r2 + b, sum);
      }
    }
  }

  const t012 = arenaAllocF64(d0 * d1 * d2 * r3);
  for (let p: i32 = 0; p < d0 * d1; p++) {
    for (let i2: i32 = 0; i2 < d2; i2++) {
      for (let c: i32 = 0; c < r3; c++) {
        let sum: f64 = 0.0;
        for (let b: i32 = 0; b < r2; b++) {
          sum += getF64(t01, p * r2 + b) * getF64(g2, (b * d2 + i2) * r3 + c);
        }
        setF64(t012, (p * d2 + i2) * r3 + c, sum);
      }
    }
  }

  const recon = arenaAllocF64(total);
  matMul(recon, t012, g3, d0 * d1 * d2, r3, d3);

  const origNorm = vecNorm2(tensor, total);
  const diffNorm = frobeniusDiff(tensor, recon, total);
  const relErr = origNorm > 1e-12 ? diffNorm / origNorm : diffNorm;

  let h = hashU64(accHash, <u64>(r1 * 100 + r2 * 10 + r3));
  for (let i: i32 = 0; i < r1; i++) h = hashF64(h, getF64(s1, i));
  for (let i: i32 = 0; i < r2; i++) h = hashF64(h, getF64(s2, i));
  for (let i: i32 = 0; i < r3; i++) h = hashF64(h, getF64(s3, i));
  h = hashF64(h, relErr);
  h = hashF64(h, getF64(recon, 0) + getF64(recon, total - 1));

  arenaRestore(mark);
  return h;
}
