// Stride 8 doubles (64 bytes) per row so every row is 16-byte SIMD128 aligned
export const MAX_N: i32 = 8;
export const MAT_BYTES: i32 = 64 * 8; // 8x8 f64 = 512 bytes

@inline
export function matZero(ptr: usize): void {
  memory.fill(ptr, 0, <usize>MAT_BYTES);
}

@inline
export function matCopy(dst: usize, src: usize): void {
  memory.copy(dst, src, <usize>MAT_BYTES);
}

@inline
export function matGet(ptr: usize, r: i32, c: i32): f64 {
  return load<f64>(ptr + (<usize>((r << 3) + c) << 3));
}

@inline
export function matSet(ptr: usize, r: i32, c: i32, v: f64): void {
  store<f64>(ptr + (<usize>((r << 3) + c) << 3), v);
}

export function matIdentity(ptr: usize, n: i32): void {
  matZero(ptr);
  for (let i: i32 = 0; i < n; i++) {
    matSet(ptr, i, i, 1.0);
  }
}

export function matTranspose(src: usize, dst: usize, rows: i32, cols: i32): void {
  matZero(dst);
  for (let i: i32 = 0; i < rows; i++) {
    for (let j: i32 = 0; j < cols; j++) {
      matSet(dst, j, i, matGet(src, i, j));
    }
  }
}

// SIMD128 f64x2 matrix multiply: C = A * B for n <= 8 (all rows stride 8)
export function matMulSimd(A: usize, B: usize, C: usize, rowsA: i32, colsA: i32, colsB: i32): void {
  matZero(C);
  for (let i: i32 = 0; i < rowsA; i++) {
    let c01 = f64x2.splat(0.0);
    let c23 = f64x2.splat(0.0);
    let c45 = f64x2.splat(0.0);
    let c67 = f64x2.splat(0.0);
    const aRowOff = <usize>(i << 3) << 3;

    for (let k: i32 = 0; k < colsA; k++) {
      const va = f64x2.splat(load<f64>(A + aRowOff + (<usize>k << 3)));
      const bRow = B + (<usize>(k << 3) << 3);
      c01 = f64x2.add(c01, f64x2.mul(va, v128.load(bRow)));
      c23 = f64x2.add(c23, f64x2.mul(va, v128.load(bRow + 16)));
      if (colsB > 4) {
        c45 = f64x2.add(c45, f64x2.mul(va, v128.load(bRow + 32)));
        c67 = f64x2.add(c67, f64x2.mul(va, v128.load(bRow + 48)));
      }
    }

    const cRow = C + (<usize>(i << 3) << 3);
    v128.store(cRow, c01);
    v128.store(cRow + 16, c23);
    if (colsB > 4) {
      v128.store(cRow + 32, c45);
      v128.store(cRow + 48, c67);
    }
  }
}

export function matVecSimd(A: usize, x: usize, y: usize, rows: i32, cols: i32): void {
  const x01 = v128.load(x);
  const x23 = v128.load(x + 16);
  const x45 = v128.load(x + 32);
  const x67 = v128.load(x + 48);

  for (let i: i32 = 0; i < rows; i++) {
    const row = A + (<usize>(i << 3) << 3);
    let acc = f64x2.mul(v128.load(row), x01);
    acc = f64x2.add(acc, f64x2.mul(v128.load(row + 16), x23));
    if (cols > 4) {
      acc = f64x2.add(acc, f64x2.mul(v128.load(row + 32), x45));
      acc = f64x2.add(acc, f64x2.mul(v128.load(row + 48), x67));
    }
    store<f64>(y + (<usize>i << 3), f64x2.extract_lane(acc, 0) + f64x2.extract_lane(acc, 1));
  }
}

// Solves A * X = B in-place on scratch LU matrix for multi-RHS B (n x rhsCols), writing X into B
const LU_SCRATCH: usize = memory.data(MAT_BYTES);

export function solveLinearMultiRhs(A: usize, B: usize, n: i32, rhsCols: i32): bool {
  matCopy(LU_SCRATCH, A);

  for (let col: i32 = 0; col < n; col++) {
    let piv = col;
    let maxV = Math.abs(matGet(LU_SCRATCH, col, col));
    for (let r: i32 = col + 1; r < n; r++) {
      const v = Math.abs(matGet(LU_SCRATCH, r, col));
      if (v > maxV) {
        maxV = v;
        piv = r;
      }
    }
    if (maxV < 1e-13) return false;

    if (piv != col) {
      for (let k: i32 = col; k < n; k++) {
        const t = matGet(LU_SCRATCH, col, k);
        matSet(LU_SCRATCH, col, k, matGet(LU_SCRATCH, piv, k));
        matSet(LU_SCRATCH, piv, k, t);
      }
      for (let k: i32 = 0; k < rhsCols; k++) {
        const t = matGet(B, col, k);
        matSet(B, col, k, matGet(B, piv, k));
        matSet(B, piv, k, t);
      }
    }

    const invDiag = 1.0 / matGet(LU_SCRATCH, col, col);
    for (let r: i32 = col + 1; r < n; r++) {
      const fac = matGet(LU_SCRATCH, r, col) * invDiag;
      if (fac == 0.0) continue;
      for (let k: i32 = col + 1; k < n; k++) {
        matSet(LU_SCRATCH, r, k, matGet(LU_SCRATCH, r, k) - fac * matGet(LU_SCRATCH, col, k));
      }
      for (let k: i32 = 0; k < rhsCols; k++) {
        matSet(B, r, k, matGet(B, r, k) - fac * matGet(B, col, k));
      }
    }
  }

  for (let i: i32 = n - 1; i >= 0; i--) {
    const invD = 1.0 / matGet(LU_SCRATCH, i, i);
    for (let c: i32 = 0; c < rhsCols; c++) {
      let s = matGet(B, i, c);
      for (let k: i32 = i + 1; k < n; k++) {
        s -= matGet(LU_SCRATCH, i, k) * matGet(B, k, c);
      }
      matSet(B, i, c, s * invD);
    }
  }

  return true;
}
