// Lawson-Hanson Active-Set Non-Negative Least Squares (NNLS)
// with incremental Givens QR workspace (Q^T, R, Q^T*b) and Wasm 3.0 relaxed-SIMD kernels.

export const MAX_M: i32 = 128;
export const MAX_N: i32 = 96;

// Column-major A (MAX_M x MAX_N)
export const A_PTR: usize = memory.data(MAX_M * MAX_N * 8);
export const B_PTR: usize = memory.data(MAX_M * 8);
export const X_PTR: usize = memory.data(MAX_N * 8);
export const W_PTR: usize = memory.data(MAX_N * 8);
export const RES_PTR: usize = memory.data(MAX_M * 8);

// Incremental QR workspace: QT (m x m row-major), R (m x n col-major), qtb (m)
export const QT_PTR: usize = memory.data(MAX_M * MAX_M * 8);
export const R_PTR: usize = memory.data(MAX_M * MAX_N * 8);
export const QTB_PTR: usize = memory.data(MAX_M * 8);
export const S_PTR: usize = memory.data(MAX_N * 8);

// Active/passive index sets
export const IN_PASSIVE_PTR: usize = memory.data(MAX_N); // u8 boolean
export const PASSIVE_LIST_PTR: usize = memory.data(MAX_N * 4); // i32 indices

export var gOuterIters: i32 = 0;
export var gInnerIters: i32 = 0;
export var gActiveCount: i32 = 0;

@inline
function getF64(base: usize, idx: i32): f64 {
  return load<f64>(base + (<usize>idx << 3));
}

@inline
function setF64(base: usize, idx: i32, v: f64): void {
  store<f64>(base + (<usize>idx << 3), v);
}

@inline
function getI32(base: usize, idx: i32): i32 {
  return load<i32>(base + (<usize>idx << 2));
}

@inline
function setI32(base: usize, idx: i32, v: i32): void {
  store<i32>(base + (<usize>idx << 2), v);
}

/**
 * Vectorized dot product of two contiguous f64 slices of length `len`
 * using Wasm 3.0 relaxed-SIMD i64x2.relaxed_laneselect + f64x2 accumulation.
 */
@inline
export function simdDot(ptrA: usize, ptrB: usize, len: i32): f64 {
  let acc = f64x2.splat(0.0);
  const zero = f64x2.splat(0.0);
  const mask = i64x2.splat(-1);
  let i: i32 = 0;
  for (; i + 1 < len; i += 2) {
    const off = <usize>i << 3;
    const va = i64x2.relaxed_laneselect(v128.load(ptrA + off), zero, mask);
    const vb = i64x2.relaxed_laneselect(v128.load(ptrB + off), zero, mask);
    acc = f64x2.add(acc, f64x2.mul(va, vb));
  }
  let sum = f64x2.extract_lane(acc, 0) + f64x2.extract_lane(acc, 1);
  if (i < len) {
    sum += getF64(ptrA, i) * getF64(ptrB, i);
  }
  return sum;
}

/**
 * Applies Givens rotation (c, s) to two contiguous f64 rows of length `len`:
 *   row0' =  c * row0 + s * row1
 *   row1' = -s * row0 + c * row1
 */
@inline
function applyGivensRows(row0Ptr: usize, row1Ptr: usize, len: i32, c: f64, s: f64): void {
  const vc = f64x2.splat(c);
  const vs = f64x2.splat(s);
  const zero = f64x2.splat(0.0);
  const mask = i64x2.splat(-1);
  let i: i32 = 0;
  for (; i + 1 < len; i += 2) {
    const off = <usize>i << 3;
    const v0 = i64x2.relaxed_laneselect(v128.load(row0Ptr + off), zero, mask);
    const v1 = i64x2.relaxed_laneselect(v128.load(row1Ptr + off), zero, mask);
    const n0 = f64x2.add(f64x2.mul(vc, v0), f64x2.mul(vs, v1));
    const n1 = f64x2.sub(f64x2.mul(vc, v1), f64x2.mul(vs, v0));
    v128.store(row0Ptr + off, n0);
    v128.store(row1Ptr + off, n1);
  }
  if (i < len) {
    const a = getF64(row0Ptr, i);
    const b = getF64(row1Ptr, i);
    setF64(row0Ptr, i, c * a + s * b);
    setF64(row1Ptr, i, -s * a + c * b);
  }
}

@inline
function givensCS(a: f64, b: f64): StaticArray<f64> {
  const out = new StaticArray<f64>(3); // [c, s, r]
  if (b == 0.0) {
    out[0] = 1.0;
    out[1] = 0.0;
    out[2] = a;
  } else if (a == 0.0) {
    out[0] = 0.0;
    out[1] = b >= 0.0 ? 1.0 : -1.0;
    out[2] = Math.abs(b);
  } else if (Math.abs(b) > Math.abs(a)) {
    const t = a / b;
    const u = Math.sqrt(1.0 + t * t) * (b >= 0.0 ? 1.0 : -1.0);
    const s = 1.0 / u;
    const c = s * t;
    out[0] = c;
    out[1] = s;
    out[2] = b * u;
  } else {
    const t = b / a;
    const u = Math.sqrt(1.0 + t * t) * (a >= 0.0 ? 1.0 : -1.0);
    const c = 1.0 / u;
    const s = c * t;
    out[0] = c;
    out[1] = s;
    out[2] = a * u;
  }
  return out;
}

/**
 * Computes residual res = b - A*x and dual gradient w = A^T * res.
 */
export function computeResidualAndDual(m: i32, n: i32): void {
  memory.copy(RES_PTR, B_PTR, <usize>(m << 3));
  for (let j: i32 = 0; j < n; j++) {
    const xj = getF64(X_PTR, j);
    if (xj == 0.0) continue;
    const colBase = j * m;
    for (let i: i32 = 0; i < m; i++) {
      setF64(RES_PTR, i, getF64(RES_PTR, i) - getF64(A_PTR, colBase + i) * xj);
    }
  }
  for (let j: i32 = 0; j < n; j++) {
    const colPtr = A_PTR + (<usize>(j * m) << 3);
    setF64(W_PTR, j, simdDot(colPtr, RES_PTR, m));
  }
}

/**
 * Appends column `colIdx` of A into the passive QR workspace (`np` -> `np + 1`),
 * transforming `col = QT * A[:, colIdx]` and zeroing subdiagonal entries via Givens.
 */
function qrAppendCol(m: i32, colIdx: i32, np: i32): i32 {
  const aColPtr = A_PTR + (<usize>(colIdx * m) << 3);
  const rColOff = np * m;
  for (let r: i32 = 0; r < m; r++) {
    const qtRowPtr = QT_PTR + (<usize>(r * m) << 3);
    setF64(R_PTR, rColOff + r, simdDot(qtRowPtr, aColPtr, m));
  }

  for (let i: i32 = m - 1; i > np; i--) {
    const top = getF64(R_PTR, rColOff + i - 1);
    const bot = getF64(R_PTR, rColOff + i);
    if (bot == 0.0) continue;
    const cs = givensCS(top, bot);
    const c = cs[0];
    const s = cs[1];
    setF64(R_PTR, rColOff + i - 1, cs[2]);
    setF64(R_PTR, rColOff + i, 0.0);

    const q0 = getF64(QTB_PTR, i - 1);
    const q1 = getF64(QTB_PTR, i);
    setF64(QTB_PTR, i - 1, c * q0 + s * q1);
    setF64(QTB_PTR, i, -s * q0 + c * q1);

    const qt0Ptr = QT_PTR + (<usize>((i - 1) * m) << 3);
    const qt1Ptr = QT_PTR + (<usize>(i * m) << 3);
    applyGivensRows(qt0Ptr, qt1Ptr, m, c, s);
  }

  store<u8>(IN_PASSIVE_PTR + <usize>colIdx, 1);
  setI32(PASSIVE_LIST_PTR, np, colIdx);
  return np + 1;
}

/**
 * Deletes passive column at position `delPos` (0 <= delPos < np) and restores
 * upper-triangular R via Givens Hessenberg elimination across columns `delPos .. np-2`.
 */
function qrDeleteCol(m: i32, delPos: i32, np: i32): i32 {
  const colIdx = getI32(PASSIVE_LIST_PTR, delPos);
  store<u8>(IN_PASSIVE_PTR + <usize>colIdx, 0);

  for (let k: i32 = delPos; k < np - 1; k++) {
    setI32(PASSIVE_LIST_PTR, k, getI32(PASSIVE_LIST_PTR, k + 1));
    const dstOff = k * m;
    const srcOff = (k + 1) * m;
    memory.copy(R_PTR + (<usize>dstOff << 3), R_PTR + (<usize>srcOff << 3), <usize>(m << 3));
  }
  const newNp = np - 1;

  for (let cCol: i32 = delPos; cCol < newNp; cCol++) {
    const r0 = cCol;
    const r1 = cCol + 1;
    const top = getF64(R_PTR, cCol * m + r0);
    const bot = getF64(R_PTR, cCol * m + r1);
    if (bot == 0.0) continue;
    const cs = givensCS(top, bot);
    const c = cs[0];
    const s = cs[1];
    setF64(R_PTR, cCol * m + r0, cs[2]);
    setF64(R_PTR, cCol * m + r1, 0.0);

    for (let j: i32 = cCol + 1; j < newNp; j++) {
      const a = getF64(R_PTR, j * m + r0);
      const b = getF64(R_PTR, j * m + r1);
      setF64(R_PTR, j * m + r0, c * a + s * b);
      setF64(R_PTR, j * m + r1, -s * a + c * b);
    }

    const q0 = getF64(QTB_PTR, r0);
    const q1 = getF64(QTB_PTR, r1);
    setF64(QTB_PTR, r0, c * q0 + s * q1);
    setF64(QTB_PTR, r1, -s * q0 + c * q1);

    const qt0Ptr = QT_PTR + (<usize>(r0 * m) << 3);
    const qt1Ptr = QT_PTR + (<usize>(r1 * m) << 3);
    applyGivensRows(qt0Ptr, qt1Ptr, m, c, s);
  }

  return newNp;
}

/**
 * Solves R[0..np-1, 0..np-1] * s = qtb[0..np-1] by back-substitution.
 */
function solvePassiveUpperTri(m: i32, np: i32): void {
  for (let i: i32 = np - 1; i >= 0; i--) {
    let sum = getF64(QTB_PTR, i);
    for (let j: i32 = i + 1; j < np; j++) {
      sum -= getF64(R_PTR, j * m + i) * getF64(S_PTR, j);
    }
    const diag = getF64(R_PTR, i * m + i);
    setF64(S_PTR, i, Math.abs(diag) > 1e-15 ? sum / diag : 0.0);
  }
}

/**
 * Executes Lawson-Hanson active-set NNLS: min_{x >= 0} ||A*x - b||_2.
 */
export function solveNnls(m: i32, n: i32, maxOuter: i32): void {
  memory.fill(X_PTR, 0, <usize>(n << 3));
  memory.fill(IN_PASSIVE_PTR, 0, <usize>n);
  memory.fill(QT_PTR, 0, <usize>(m * m << 3));
  for (let i: i32 = 0; i < m; i++) {
    setF64(QT_PTR, i * m + i, 1.0);
  }
  memory.copy(QTB_PTR, B_PTR, <usize>(m << 3));

  let np: i32 = 0;
  gOuterIters = 0;
  gInnerIters = 0;

  // Scale dual tolerance by matrix norm
  let aFrob2: f64 = 0.0;
  for (let i: i32 = 0; i < m * n; i++) {
    const v = getF64(A_PTR, i);
    aFrob2 += v * v;
  }
  const eps = 1e-11 * Math.sqrt(aFrob2 + 1.0);

  for (let outer: i32 = 0; outer < maxOuter; outer++) {
    computeResidualAndDual(m, n);

    // Find active variable t in Z maximizing dual gradient w[t]
    let bestT: i32 = -1;
    let bestW: f64 = eps;
    for (let j: i32 = 0; j < n; j++) {
      if (load<u8>(IN_PASSIVE_PTR + <usize>j) == 0) {
        const wj = getF64(W_PTR, j);
        if (wj > bestW) {
          bestW = wj;
          bestT = j;
        }
      }
    }
    if (bestT < 0 || np >= m) {
      break;
    }

    gOuterIters++;
    np = qrAppendCol(m, bestT, np);

    // Inner feasibility projection loop
    for (let inner: i32 = 0; inner < n * 2; inner++) {
      if (np == 0) break;
      gInnerIters++;
      solvePassiveUpperTri(m, np);

      let allPos = true;
      for (let k: i32 = 0; k < np; k++) {
        if (getF64(S_PTR, k) <= 0.0) {
          allPos = false;
          break;
        }
      }
      if (allPos) {
        for (let k: i32 = 0; k < np; k++) {
          const col = getI32(PASSIVE_LIST_PTR, k);
          setF64(X_PTR, col, getF64(S_PTR, k));
        }
        break;
      }

      // Compute maximum feasible step alpha in [0, 1]
      let alpha: f64 = 1.0;
      for (let k: i32 = 0; k < np; k++) {
        const sk = getF64(S_PTR, k);
        if (sk <= 0.0) {
          const col = getI32(PASSIVE_LIST_PTR, k);
          const xk = getF64(X_PTR, col);
          const ratio = xk / (xk - sk);
          if (ratio < alpha) alpha = ratio;
        }
      }

      for (let k: i32 = 0; k < np; k++) {
        const col = getI32(PASSIVE_LIST_PTR, k);
        const xk = getF64(X_PTR, col);
        const sk = getF64(S_PTR, k);
        const nx = xk + alpha * (sk - xk);
        setF64(X_PTR, col, nx > 1e-13 ? nx : 0.0);
      }

      // Remove newly zeroed passive variables and downdate QR
      let k: i32 = np - 1;
      while (k >= 0) {
        const col = getI32(PASSIVE_LIST_PTR, k);
        if (getF64(X_PTR, col) <= 1e-13) {
          setF64(X_PTR, col, 0.0);
          np = qrDeleteCol(m, k, np);
        }
        k--;
      }
    }
  }

  gActiveCount = n - np;
}
