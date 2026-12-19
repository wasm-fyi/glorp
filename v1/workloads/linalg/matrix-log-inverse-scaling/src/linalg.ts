import { allocF64, allocI32, arenaMark, arenaRestore, getF64, getI32, setF64, setI32 } from "./arena";

export function matZero(a: usize, n: i32): void {
  const nn = n * n;
  for (let i: i32 = 0; i < nn; i++) {
    setF64(a, i, 0.0);
  }
}

export function matIdentity(a: usize, n: i32): void {
  matZero(a, n);
  for (let i: i32 = 0; i < n; i++) {
    setF64(a, i * n + i, 1.0);
  }
}

export function matCopy(dst: usize, src: usize, n: i32): void {
  const nn = n * n;
  for (let i: i32 = 0; i < nn; i++) {
    setF64(dst, i, getF64(src, i));
  }
}

export function matAddScaled(dst: usize, a: usize, alpha: f64, b: usize, beta: f64, n: i32): void {
  const nn = n * n;
  for (let i: i32 = 0; i < nn; i++) {
    setF64(dst, i, alpha * getF64(a, i) + beta * getF64(b, i));
  }
}

export function matScale(dst: usize, src: usize, s: f64, n: i32): void {
  const nn = n * n;
  for (let i: i32 = 0; i < nn; i++) {
    setF64(dst, i, getF64(src, i) * s);
  }
}

export function matMul(c: usize, a: usize, b: usize, n: i32): void {
  for (let i: i32 = 0; i < n; i++) {
    const rowOff = i * n;
    for (let j: i32 = 0; j < n; j++) {
      let sum: f64 = 0.0;
      for (let k: i32 = 0; k < n; k++) {
        sum += getF64(a, rowOff + k) * getF64(b, k * n + j);
      }
      setF64(c, rowOff + j, sum);
    }
  }
}

export function matOneNorm(a: usize, n: i32): f64 {
  let maxCol: f64 = 0.0;
  for (let j: i32 = 0; j < n; j++) {
    let colSum: f64 = 0.0;
    for (let i: i32 = 0; i < n; i++) {
      colSum += Math.abs(getF64(a, i * n + j));
    }
    if (colSum > maxCol) maxCol = colSum;
  }
  return maxCol;
}

export function matMinusIOneNorm(a: usize, n: i32): f64 {
  let maxCol: f64 = 0.0;
  for (let j: i32 = 0; j < n; j++) {
    let colSum: f64 = 0.0;
    for (let i: i32 = 0; i < n; i++) {
      const v = getF64(a, i * n + j) - (i == j ? 1.0 : 0.0);
      colSum += Math.abs(v);
    }
    if (colSum > maxCol) maxCol = colSum;
  }
  return maxCol;
}

export function matFrobNorm(a: usize, n: i32): f64 {
  let s: f64 = 0.0;
  const nn = n * n;
  for (let i: i32 = 0; i < nn; i++) {
    const v = getF64(a, i);
    s += v * v;
  }
  return Math.sqrt(s);
}

export function matDiffFrobNorm(a: usize, b: usize, n: i32): f64 {
  let s: f64 = 0.0;
  const nn = n * n;
  for (let i: i32 = 0; i < nn; i++) {
    const d = getF64(a, i) - getF64(b, i);
    s += d * d;
  }
  return Math.sqrt(s);
}

export function matTrace(a: usize, n: i32): f64 {
  let tr: f64 = 0.0;
  for (let i: i32 = 0; i < n; i++) {
    tr += getF64(a, i * n + i);
  }
  return tr;
}

// In-place LU factorization of `lu` with partial pivoting; returns log(|det|) or -1e300 if singular.
export function luFactor(lu: usize, piv: usize, n: i32): f64 {
  for (let i: i32 = 0; i < n; i++) {
    setI32(piv, i, i);
  }
  let logAbsDet: f64 = 0.0;
  for (let k: i32 = 0; k < n; k++) {
    let bestRow = k;
    let bestVal: f64 = Math.abs(getF64(lu, k * n + k));
    for (let i: i32 = k + 1; i < n; i++) {
      const av = Math.abs(getF64(lu, i * n + k));
      if (av > bestVal) {
        bestVal = av;
        bestRow = i;
      }
    }
    if (bestVal < 1.0e-15) {
      return -1.0e300;
    }
    if (bestRow != k) {
      for (let j: i32 = 0; j < n; j++) {
        const tmp = getF64(lu, k * n + j);
        setF64(lu, k * n + j, getF64(lu, bestRow * n + j));
        setF64(lu, bestRow * n + j, tmp);
      }
      const tp = getI32(piv, k);
      setI32(piv, k, getI32(piv, bestRow));
      setI32(piv, bestRow, tp);
    }
    const diag = getF64(lu, k * n + k);
    logAbsDet += Math.log(Math.abs(diag));
    const invDiag = 1.0 / diag;
    for (let i: i32 = k + 1; i < n; i++) {
      const f = getF64(lu, i * n + k) * invDiag;
      setF64(lu, i * n + k, f);
      for (let j: i32 = k + 1; j < n; j++) {
        setF64(lu, i * n + j, getF64(lu, i * n + j) - f * getF64(lu, k * n + j));
      }
    }
  }
  return logAbsDet;
}

// Solves A * X = B where A is n x n and B is n x n; stores solution in X.
export function matSolve(a: usize, b: usize, x: usize, n: i32): bool {
  const mark = arenaMark();
  const lu = allocF64(n * n);
  const piv = allocI32(n);
  matCopy(lu, a, n);
  const ld = luFactor(lu, piv, n);
  if (ld < -1.0e200) {
    arenaRestore(mark);
    return false;
  }

  for (let col: i32 = 0; col < n; col++) {
    for (let i: i32 = 0; i < n; i++) {
      const pr = getI32(piv, i);
      setF64(x, i * n + col, getF64(b, pr * n + col));
    }
    // Forward substitution L * y = P * b
    for (let i: i32 = 0; i < n; i++) {
      let s = getF64(x, i * n + col);
      for (let k: i32 = 0; k < i; k++) {
        s -= getF64(lu, i * n + k) * getF64(x, k * n + col);
      }
      setF64(x, i * n + col, s);
    }
    // Back substitution U * x = y
    for (let i: i32 = n - 1; i >= 0; i--) {
      let s = getF64(x, i * n + col);
      for (let k: i32 = i + 1; k < n; k++) {
        s -= getF64(lu, i * n + k) * getF64(x, k * n + col);
      }
      setF64(x, i * n + col, s / getF64(lu, i * n + i));
    }
  }

  arenaRestore(mark);
  return true;
}

// Computes A^{-1} into invA and returns log(|det(A)|).
export function matInverseAndLogDet(a: usize, invA: usize, n: i32): f64 {
  const mark = arenaMark();
  const lu = allocF64(n * n);
  const piv = allocI32(n);
  matCopy(lu, a, n);
  const logDet = luFactor(lu, piv, n);
  if (logDet < -1.0e200) {
    arenaRestore(mark);
    return logDet;
  }

  for (let col: i32 = 0; col < n; col++) {
    for (let i: i32 = 0; i < n; i++) {
      const pr = getI32(piv, i);
      setF64(invA, i * n + col, pr == col ? 1.0 : 0.0);
    }
    for (let i: i32 = 0; i < n; i++) {
      let s = getF64(invA, i * n + col);
      for (let k: i32 = 0; k < i; k++) {
        s -= getF64(lu, i * n + k) * getF64(invA, k * n + col);
      }
      setF64(invA, i * n + col, s);
    }
    for (let i: i32 = n - 1; i >= 0; i--) {
      let s = getF64(invA, i * n + col);
      for (let k: i32 = i + 1; k < n; k++) {
        s -= getF64(lu, i * n + k) * getF64(invA, k * n + col);
      }
      setF64(invA, i * n + col, s / getF64(lu, i * n + i));
    }
  }

  arenaRestore(mark);
  return logDet;
}
