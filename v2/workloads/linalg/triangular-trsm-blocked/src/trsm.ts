// Column-major Level-3 BLAS blocked triangular TRSM solver with f64x2 SIMD128 kernels.

@inline
function ptrAt(base: usize, row: i32, col: i32, ld: i32): usize {
  return base + ((<usize>(col * ld + row)) << 3);
}

// Column vector y[0..len] -= alpha * x[0..len] using f64x2 SIMD128
@inline
function colSubAxpySimd(yPtr: usize, xPtr: usize, alpha: f64, len: i32): void {
  const va = f64x2.splat(alpha);
  let i: i32 = 0;
  const len2 = len & ~1;
  for (; i < len2; i += 2) {
    const off = (<usize>i) << 3;
    const vy = v128.load(yPtr + off);
    const vx = v128.load(xPtr + off);
    v128.store(yPtr + off, f64x2.sub(vy, f64x2.mul(va, vx)));
  }
  if (i < len) {
    const off = (<usize>i) << 3;
    store<f64>(yPtr + off, load<f64>(yPtr + off) - alpha * load<f64>(xPtr + off));
  }
}

// Column vector y[0..len] *= scale using f64x2 SIMD128
@inline
function colScaleSimd(yPtr: usize, scale: f64, len: i32): void {
  const vs = f64x2.splat(scale);
  let i: i32 = 0;
  const len2 = len & ~1;
  for (; i < len2; i += 2) {
    const off = (<usize>i) << 3;
    v128.store(yPtr + off, f64x2.mul(v128.load(yPtr + off), vs));
  }
  if (i < len) {
    const off = (<usize>i) << 3;
    store<f64>(yPtr + off, load<f64>(yPtr + off) * scale);
  }
}

// Unblocked column-major lower TRSM: solves L * X = alpha * B in place on B (m x n)
export function trsmUnblockedLower(
  m: i32,
  n: i32,
  alpha: f64,
  lBase: usize,
  ldl: i32,
  bBase: usize,
  ldb: i32
): void {
  for (let j: i32 = 0; j < n; j++) {
    const bCol = ptrAt(bBase, 0, j, ldb);
    if (alpha != 1.0) {
      colScaleSimd(bCol, alpha, m);
    }
    for (let k: i32 = 0; k < m; k++) {
      const bkjPtr = bCol + ((<usize>k) << 3);
      let bkj = load<f64>(bkjPtr);
      if (bkj != 0.0) {
        const lkk = load<f64>(ptrAt(lBase, k, k, ldl));
        bkj /= lkk;
        store<f64>(bkjPtr, bkj);
        const rem = m - k - 1;
        if (rem > 0) {
          colSubAxpySimd(
            bCol + ((<usize>(k + 1)) << 3),
            ptrAt(lBase, k + 1, k, ldl),
            bkj,
            rem
          );
        }
      }
    }
  }
}

// Trailing GEMM update: C[m x n] = beta * C[m x n] - A[m x k] * B[k x n] (column-major)
export function gemmSubSimd(
  m: i32,
  n: i32,
  k: i32,
  aBase: usize,
  lda: i32,
  bBase: usize,
  ldb: i32,
  beta: f64,
  cBase: usize,
  ldc: i32
): void {
  for (let j: i32 = 0; j < n; j++) {
    const cCol = ptrAt(cBase, 0, j, ldc);
    if (beta != 1.0) {
      colScaleSimd(cCol, beta, m);
    }
    const bCol = ptrAt(bBase, 0, j, ldb);
    for (let p: i32 = 0; p < k; p++) {
      const bpj = load<f64>(bCol + ((<usize>p) << 3));
      if (bpj != 0.0) {
        colSubAxpySimd(cCol, ptrAt(aBase, 0, p, lda), bpj, m);
      }
    }
  }
}

// Recursive Level-3 BLAS blocked lower TRSM: solves L * X = alpha * B
export function trsmBlockedLower(
  m: i32,
  n: i32,
  alpha: f64,
  lBase: usize,
  ldl: i32,
  bBase: usize,
  ldb: i32,
  nb: i32
): void {
  if (m <= nb) {
    trsmUnblockedLower(m, n, alpha, lBase, ldl, bBase, ldb);
    return;
  }

  const m1 = (m >> 1) & ~1;
  const m2 = m - m1;

  // 1. Solve top diagonal panel L00 * X0 = alpha * B0
  trsmBlockedLower(m1, n, alpha, lBase, ldl, bBase, ldb, nb);

  // 2. Trailing GEMM update B1 = alpha * B1 - L10 * X0
  gemmSubSimd(
    m2,
    n,
    m1,
    ptrAt(lBase, m1, 0, ldl),
    ldl,
    bBase,
    ldb,
    alpha,
    ptrAt(bBase, m1, 0, ldb),
    ldb
  );

  // 3. Solve bottom diagonal panel L11 * X1 = B1_updated (alpha = 1.0)
  trsmBlockedLower(m2, n, 1.0, ptrAt(lBase, m1, m1, ldl), ldl, ptrAt(bBase, m1, 0, ldb), ldb, nb);
}

// Unblocked column-major upper TRSM: solves U * X = alpha * B
export function trsmUnblockedUpper(
  m: i32,
  n: i32,
  alpha: f64,
  uBase: usize,
  ldu: i32,
  bBase: usize,
  ldb: i32
): void {
  for (let j: i32 = 0; j < n; j++) {
    const bCol = ptrAt(bBase, 0, j, ldb);
    if (alpha != 1.0) {
      colScaleSimd(bCol, alpha, m);
    }
    for (let k: i32 = m - 1; k >= 0; k--) {
      const bkjPtr = bCol + ((<usize>k) << 3);
      let bkj = load<f64>(bkjPtr);
      if (bkj != 0.0) {
        const ukk = load<f64>(ptrAt(uBase, k, k, ldu));
        bkj /= ukk;
        store<f64>(bkjPtr, bkj);
        if (k > 0) {
          colSubAxpySimd(bCol, ptrAt(uBase, 0, k, ldu), bkj, k);
        }
      }
    }
  }
}

// Recursive Level-3 BLAS blocked upper TRSM: solves U * X = alpha * B
export function trsmBlockedUpper(
  m: i32,
  n: i32,
  alpha: f64,
  uBase: usize,
  ldu: i32,
  bBase: usize,
  ldb: i32,
  nb: i32
): void {
  if (m <= nb) {
    trsmUnblockedUpper(m, n, alpha, uBase, ldu, bBase, ldb);
    return;
  }

  const m1 = (m >> 1) & ~1;
  const m2 = m - m1;

  // 1. Solve bottom diagonal panel U11 * X1 = alpha * B1
  trsmBlockedUpper(m2, n, alpha, ptrAt(uBase, m1, m1, ldu), ldu, ptrAt(bBase, m1, 0, ldb), ldb, nb);

  // 2. Trailing GEMM update B0 = alpha * B0 - U01 * X1
  gemmSubSimd(
    m1,
    n,
    m2,
    ptrAt(uBase, 0, m1, ldu),
    ldu,
    ptrAt(bBase, m1, 0, ldb),
    ldb,
    alpha,
    bBase,
    ldb
  );

  // 3. Solve top diagonal panel U00 * X0 = B0_updated (alpha = 1.0)
  trsmBlockedUpper(m1, n, 1.0, uBase, ldu, bBase, ldb, nb);
}
