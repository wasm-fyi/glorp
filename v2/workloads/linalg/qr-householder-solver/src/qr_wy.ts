// Column-major Blocked Householder QR with Compact WY Representation (Q = I - Y * T * Y^T).
import {
  arenaAllocF64, arenaRestore, arenaSave, getF64, setF64,
  simdAxpy, simdDot, simdScale, vecNorm2,
} from "./arena";

@inline
function colPtr(mat: usize, ld: i32, col: i32, row: i32 = 0): usize {
  return mat + ((<usize>(col * ld + row)) << 3);
}

// Compute Householder reflector for x[0..len-1]:
// Overwrites x[0] with beta, x[1..len-1] with v[1..len-1] (with v[0]=1), returns tau.
function householderGen(xPtr: usize, len: i32): f64 {
  if (len <= 0) return 0.0;
  const x0 = load<f64>(xPtr);
  if (len == 1) {
    return 0.0;
  }
  const tailPtr = xPtr + 8;
  const sigma = simdDot(tailPtr, tailPtr, len - 1);
  if (sigma == 0.0) {
    return 0.0;
  }
  const norm = Math.sqrt(x0 * x0 + sigma);
  const beta = x0 <= 0.0 ? norm : -norm;
  const v0 = x0 - beta;
  const tau = (beta - x0) / beta;
  simdScale(tailPtr, 1.0 / v0, len - 1);
  store<f64>(xPtr, beta);
  return tau;
}

// Form compact WY block T (kb x kb, column-major) from Householder vectors stored
// in lower trapezoid of Y = A[k..m-1, k..k+kb-1] and tau[k..k+kb-1].
function buildCompactWT(
  a: usize,
  m: i32,
  k: i32,
  kb: i32,
  tau: usize,
  tMat: usize,
  zWork: usize
): void {
  const rows = m - k;
  for (let j: i32 = 0; j < kb; j++) {
    const tj = getF64(tau, k + j);
    if (tj == 0.0) {
      for (let i: i32 = 0; i <= j; i++) {
        setF64(tMat, j * kb + i, 0.0);
      }
      continue;
    }

    // Temporarily restore 1.0 on diagonal of Y[:, j] so full v_j can be dotted cleanly
    const colJ = colPtr(a, m, k + j, k + j);
    const savedDiag = load<f64>(colJ);
    store<f64>(colJ, 1.0);

    // z[0..j-1] = -tj * Y[j..rows-1, 0..j-1]^T * v_j[j..rows-1]
    const vTail = colPtr(a, m, k + j, k + j);
    const tailLen = rows - j;
    for (let i: i32 = 0; i < j; i++) {
      const yTail = colPtr(a, m, k + i, k + j);
      const d = simdDot(yTail, vTail, tailLen);
      setF64(zWork, i, -tj * d);
    }

    store<f64>(colJ, savedDiag);

    // T[0..j-1, j] = T[0..j-1, 0..j-1] * z[0..j-1]
    for (let i: i32 = 0; i < j; i++) {
      let s: f64 = 0.0;
      for (let p: i32 = i; p < j; p++) {
        s += getF64(tMat, p * kb + i) * getF64(zWork, p);
      }
      setF64(tMat, j * kb + i, s);
    }
    setF64(tMat, j * kb + j, tj);
  }
}

// Apply (I - Y * T^T * Y^T) to trailing block C = A[k..m-1, colStart..colEnd-1]
function applyBlockLeftTranspose(
  a: usize,
  m: i32,
  k: i32,
  kb: i32,
  tMat: usize,
  cMat: usize,
  ldc: i32,
  cRowOffset: i32,
  colStart: i32,
  colEnd: i32,
  wBuf: usize
): void {
  const nCols = colEnd - colStart;
  if (nCols <= 0) return;

  // Save R diagonals of Y and set to 1.0 temporarily
  const mark = arenaSave();
  const diagSave = arenaAllocF64(kb);
  for (let j: i32 = 0; j < kb; j++) {
    const p = colPtr(a, m, k + j, k + j);
    setF64(diagSave, j, load<f64>(p));
    store<f64>(p, 1.0);
  }

  // W (kb x nCols, column-major with stride kb) = Y^T * C
  for (let c: i32 = 0; c < nCols; c++) {
    const cCol = colPtr(cMat, ldc, colStart + c, cRowOffset);
    for (let j: i32 = 0; j < kb; j++) {
      const yCol = colPtr(a, m, k + j, k + j);
      const len = m - (k + j);
      const dot = simdDot(yCol, cCol + ((<usize>j) << 3), len);
      setF64(wBuf, c * kb + j, dot);
    }
  }

  // W <- T^T * W (T is kb x kb upper triangular, so T^T is lower triangular)
  for (let c: i32 = 0; c < nCols; c++) {
    const wColOff = c * kb;
    for (let j: i32 = kb - 1; j >= 0; j--) {
      let s: f64 = 0.0;
      for (let i: i32 = 0; i <= j; i++) {
        s += getF64(tMat, j * kb + i) * getF64(wBuf, wColOff + i);
      }
      setF64(wBuf, wColOff + j, s);
    }
  }

  // C <- C - Y * W
  for (let c: i32 = 0; c < nCols; c++) {
    const cCol = colPtr(cMat, ldc, colStart + c, cRowOffset);
    const wColOff = c * kb;
    for (let j: i32 = 0; j < kb; j++) {
      const wjc = getF64(wBuf, wColOff + j);
      if (wjc != 0.0) {
        const yCol = colPtr(a, m, k + j, k + j);
        const len = m - (k + j);
        simdAxpy(cCol + ((<usize>j) << 3), -wjc, yCol, len);
      }
    }
  }

  // Restore R diagonals
  for (let j: i32 = 0; j < kb; j++) {
    store<f64>(colPtr(a, m, k + j, k + j), getF64(diagSave, j));
  }
  arenaRestore(mark);
}

// Apply (I - Y * T * Y^T) to trailing block C = Q[k..m-1, colStart..colEnd-1]
function applyBlockLeftNormal(
  a: usize,
  m: i32,
  k: i32,
  kb: i32,
  tMat: usize,
  qMat: usize,
  qCols: i32,
  wBuf: usize
): void {
  const mark = arenaSave();
  const diagSave = arenaAllocF64(kb);
  for (let j: i32 = 0; j < kb; j++) {
    const p = colPtr(a, m, k + j, k + j);
    setF64(diagSave, j, load<f64>(p));
    store<f64>(p, 1.0);
  }

  // W (kb x (qCols - k)) = Y^T * Q[k..m-1, k..qCols-1]
  const nCols = qCols - k;
  for (let c: i32 = 0; c < nCols; c++) {
    const qCol = colPtr(qMat, m, k + c, k);
    for (let j: i32 = 0; j < kb; j++) {
      const yCol = colPtr(a, m, k + j, k + j);
      const len = m - (k + j);
      const dot = simdDot(yCol, qCol + ((<usize>j) << 3), len);
      setF64(wBuf, c * kb + j, dot);
    }
  }

  // W <- T * W (T is kb x kb upper triangular)
  for (let c: i32 = 0; c < nCols; c++) {
    const wColOff = c * kb;
    for (let i: i32 = 0; i < kb; i++) {
      let s: f64 = 0.0;
      for (let j: i32 = i; j < kb; j++) {
        s += getF64(tMat, j * kb + i) * getF64(wBuf, wColOff + j);
      }
      setF64(wBuf, wColOff + i, s);
    }
  }

  // Q <- Q - Y * W
  for (let c: i32 = 0; c < nCols; c++) {
    const qCol = colPtr(qMat, m, k + c, k);
    const wColOff = c * kb;
    for (let j: i32 = 0; j < kb; j++) {
      const wjc = getF64(wBuf, wColOff + j);
      if (wjc != 0.0) {
        const yCol = colPtr(a, m, k + j, k + j);
        const len = m - (k + j);
        simdAxpy(qCol + ((<usize>j) << 3), -wjc, yCol, len);
      }
    }
  }

  for (let j: i32 = 0; j < kb; j++) {
    store<f64>(colPtr(a, m, k + j, k + j), getF64(diagSave, j));
  }
  arenaRestore(mark);
}

// Factorize m x n column-major matrix A in-place using blocked WY Householder QR.
// Stores R in upper triangle of A, Householder vectors in strict lower trapezoid of A,
// reflector scalars in tau[0..n-1], and compact WY T blocks in tBlocks (each blockSize x blockSize).
export function qrHouseholderBlockedWY(
  a: usize,
  m: i32,
  n: i32,
  blockSize: i32,
  tau: usize,
  tBlocks: usize
): void {
  const mark = arenaSave();
  const zWork = arenaAllocF64(blockSize);
  const wBuf = arenaAllocF64(blockSize * n);

  let blkIdx: i32 = 0;
  for (let k: i32 = 0; k < n; k += blockSize) {
    const kb = k + blockSize <= n ? blockSize : (n - k);

    // Unblocked panel factorization on columns k .. k+kb-1
    for (let j: i32 = 0; j < kb; j++) {
      const col = k + j;
      const len = m - col;
      const xPtr = colPtr(a, m, col, col);
      const tj = householderGen(xPtr, len);
      setF64(tau, col, tj);

      if (tj != 0.0 && j + 1 < kb) {
        const savedBeta = load<f64>(xPtr);
        store<f64>(xPtr, 1.0);
        for (let c: i32 = j + 1; c < kb; c++) {
          const cPtr = colPtr(a, m, k + c, col);
          const dot = simdDot(xPtr, cPtr, len);
          simdAxpy(cPtr, -tj * dot, xPtr, len);
        }
        store<f64>(xPtr, savedBeta);
      }
    }

    const tMat = tBlocks + ((<usize>(blkIdx * blockSize * blockSize)) << 3);
    buildCompactWT(a, m, k, kb, tau, tMat, zWork);

    // Update trailing submatrix A[k..m-1, k+kb..n-1] via compact WY
    if (k + kb < n) {
      applyBlockLeftTranspose(a, m, k, kb, tMat, a, m, k, k + kb, n, wBuf);
    }
    blkIdx++;
  }

  arenaRestore(mark);
}

// Solve R * X = (Q^T * B)[0..n-1, 0..nrhs-1] where B is m x nrhs (column-major).
// Overwrites B with Q^T * B and writes solution X (n x nrhs, column-major).
export function qrSolveLeastSquares(
  qrFact: usize,
  m: i32,
  n: i32,
  blockSize: i32,
  tBlocks: usize,
  b: usize,
  nrhs: i32,
  x: usize
): void {
  const mark = arenaSave();
  const wBuf = arenaAllocF64(blockSize * nrhs);

  let blkIdx: i32 = 0;
  for (let k: i32 = 0; k < n; k += blockSize) {
    const kb = k + blockSize <= n ? blockSize : (n - k);
    const tMat = tBlocks + ((<usize>(blkIdx * blockSize * blockSize)) << 3);
    applyBlockLeftTranspose(qrFact, m, k, kb, tMat, b, m, k, 0, nrhs, wBuf);
    blkIdx++;
  }

  // Backward triangular solve R * x = y[0..n-1] for each RHS column
  for (let r: i32 = 0; r < nrhs; r++) {
    const bCol = colPtr(b, m, r, 0);
    const xCol = colPtr(x, n, r, 0);
    for (let i: i32 = n - 1; i >= 0; i--) {
      let s = load<f64>(bCol + ((<usize>i) << 3));
      for (let j: i32 = i + 1; j < n; j++) {
        s -= getF64(qrFact, j * m + i) * load<f64>(xCol + ((<usize>j) << 3));
      }
      const rii = getF64(qrFact, i * m + i);
      store<f64>(xCol + ((<usize>i) << 3), s / rii);
    }
  }

  arenaRestore(mark);
}

// Form explicit thin Q (m x n, column-major) by backward blocked WY accumulation.
export function qrFormThinQ(
  qrFact: usize,
  m: i32,
  n: i32,
  blockSize: i32,
  tBlocks: usize,
  qOut: usize
): void {
  const mark = arenaSave();
  const wBuf = arenaAllocF64(blockSize * n);

  memory.fill(qOut, 0, (<usize>(m * n)) << 3);
  for (let j: i32 = 0; j < n; j++) {
    setF64(qOut, j * m + j, 1.0);
  }

  const numBlocks = (n + blockSize - 1) / blockSize;
  for (let blkIdx: i32 = numBlocks - 1; blkIdx >= 0; blkIdx--) {
    const k = blkIdx * blockSize;
    const kb = k + blockSize <= n ? blockSize : (n - k);
    const tMat = tBlocks + ((<usize>(blkIdx * blockSize * blockSize)) << 3);
    applyBlockLeftNormal(qrFact, m, k, kb, tMat, qOut, n, wBuf);
  }

  arenaRestore(mark);
}

// Check ||Q^T * Q - I||_F
export function orthoErrorThin(q: usize, m: i32, n: i32): f64 {
  let errSq: f64 = 0.0;
  for (let j: i32 = 0; j < n; j++) {
    const qj = colPtr(q, m, j, 0);
    for (let i: i32 = 0; i <= j; i++) {
      const qi = colPtr(q, m, i, 0);
      const d = simdDot(qi, qj, m) - (i == j ? 1.0 : 0.0);
      errSq += i == j ? d * d : 2.0 * d * d;
    }
  }
  return Math.sqrt(errSq);
}

// Check ||A_orig - Q * R||_F / ||A_orig||_F
export function qrReconError(aOrig: usize, q: usize, qrFact: usize, m: i32, n: i32): f64 {
  const mark = arenaSave();
  const colTmp = arenaAllocF64(m);
  let diffSq: f64 = 0.0;
  let origSq: f64 = 0.0;

  for (let j: i32 = 0; j < n; j++) {
    memory.fill(colTmp, 0, (<usize>m) << 3);
    for (let k: i32 = 0; k <= j; k++) {
      const rkj = getF64(qrFact, j * m + k);
      if (rkj != 0.0) {
        simdAxpy(colTmp, rkj, colPtr(q, m, k, 0), m);
      }
    }
    const aCol = colPtr(aOrig, m, j, 0);
    origSq += simdDot(aCol, aCol, m);
    simdAxpy(colTmp, -1.0, aCol, m);
    diffSq += simdDot(colTmp, colTmp, m);
  }

  arenaRestore(mark);
  return Math.sqrt(diffSq) / Math.sqrt(origSq);
}

// Compute normal equations residual ||A^T * (A * x - b)||_2 / (||A||_F * ||b||_2)
export function normalEqResidual(aOrig: usize, x: usize, b: usize, m: i32, n: i32): f64 {
  const mark = arenaSave();
  const res = arenaAllocF64(m);
  memory.copy(res, b, (<usize>m) << 3);
  simdScale(res, -1.0, m);

  for (let j: i32 = 0; j < n; j++) {
    const xj = getF64(x, j);
    simdAxpy(res, xj, colPtr(aOrig, m, j, 0), m);
  }

  let gradSq: f64 = 0.0;
  let aFrobSq: f64 = 0.0;
  for (let j: i32 = 0; j < n; j++) {
    const aCol = colPtr(aOrig, m, j, 0);
    aFrobSq += simdDot(aCol, aCol, m);
    const g = simdDot(aCol, res, m);
    gradSq += g * g;
  }
  const bNorm = vecNorm2(b, m);
  arenaRestore(mark);
  return Math.sqrt(gradSq) / (Math.sqrt(aFrobSq) * bNorm);
}
