// Dense Linear Algebra Module: Partial-Pivoting LU, Householder QR,
// Upper-Hessenberg + Francis Real Schur QR, and One-Sided Jacobi SVD.

import {
  arenaAllocF64, arenaAllocI32, arenaRestore, arenaSave,
  getF64, getI32, matIdentity, matMul, matVec, setF64, setI32,
  vecAxpy, vecCopy, vecDot, vecNorm2, vecZero,
} from "./arena";

// --- Partial-Pivoting LU Factorization (in-place on A: n x n) ---
export function luFactor(a: usize, piv: usize, n: i32): i32 {
  for (let i: i32 = 0; i < n; i++) setI32(piv, i, i);
  let swaps: i32 = 0;

  for (let k: i32 = 0; k < n; k++) {
    let pRow = k;
    let maxVal = Math.abs(getF64(a, k * n + k));
    for (let i: i32 = k + 1; i < n; i++) {
      const v = Math.abs(getF64(a, i * n + k));
      if (v > maxVal) {
        maxVal = v;
        pRow = i;
      }
    }
    if (maxVal < 1e-15) continue;

    if (pRow != k) {
      swaps++;
      const tmpP = getI32(piv, k);
      setI32(piv, k, getI32(piv, pRow));
      setI32(piv, pRow, tmpP);
      // Swap rows k and pRow using f64x2 SIMD
      const rowK = a + ((<usize>(k * n)) << 3);
      const rowP = a + ((<usize>(pRow * n)) << 3);
      let j: i32 = 0;
      const n2 = n & ~1;
      for (; j < n2; j += 2) {
        const off = (<usize>j) << 3;
        const vk = v128.load(rowK + off);
        const vp = v128.load(rowP + off);
        v128.store(rowK + off, vp);
        v128.store(rowP + off, vk);
      }
      if (j < n) {
        const off = (<usize>j) << 3;
        const t = load<f64>(rowK + off);
        store<f64>(rowK + off, load<f64>(rowP + off));
        store<f64>(rowP + off, t);
      }
    }

    const invDiag = 1.0 / getF64(a, k * n + k);
    const tailLen = n - (k + 1);
    const rowKTail = a + ((<usize>(k * n + k + 1)) << 3);
    for (let i: i32 = k + 1; i < n; i++) {
      const mult = getF64(a, i * n + k) * invDiag;
      setF64(a, i * n + k, mult);
      if (mult != 0.0 && tailLen > 0) {
        const rowITail = a + ((<usize>(i * n + k + 1)) << 3);
        vecAxpy(rowITail, rowKTail, -mult, tailLen);
      }
    }
  }
  return swaps;
}

export function luSolve(lu: usize, piv: usize, b: usize, x: usize, n: i32): void {
  for (let i: i32 = 0; i < n; i++) {
    setF64(x, i, getF64(b, getI32(piv, i)));
  }
  // Forward substitution L y = P b
  for (let i: i32 = 1; i < n; i++) {
    const rowPtr = lu + ((<usize>(i * n)) << 3);
    const sum = vecDot(rowPtr, x, i);
    setF64(x, i, getF64(x, i) - sum);
  }
  // Backward substitution U x = y
  for (let i: i32 = n - 1; i >= 0; i--) {
    let sum: f64 = 0.0;
    const row = i * n;
    for (let j: i32 = i + 1; j < n; j++) {
      sum += getF64(lu, row + j) * getF64(x, j);
    }
    const diag = getF64(lu, row + i);
    setF64(x, i, Math.abs(diag) > 1e-15 ? (getF64(x, i) - sum) / diag : 0.0);
  }
}

// --- Thin Householder QR Factorization ---
// Factorizes A (m x n, m >= n) into Q (m x n, orthonormal columns) and R (n x n, upper triangular).
export function qrThinHouseholder(aIn: usize, qOut: usize, rOut: usize, m: i32, n: i32): void {
  const mark = arenaSave();
  const a = arenaAllocF64(m * n);
  const v = arenaAllocF64(m);
  const taus = arenaAllocF64(n);
  const vs = arenaAllocF64(m * n);
  vecCopy(a, aIn, m * n);

  for (let k: i32 = 0; k < n; k++) {
    let normSq: f64 = 0.0;
    for (let i: i32 = k; i < m; i++) {
      const val = getF64(a, i * n + k);
      setF64(v, i, val);
      normSq += val * val;
    }
    const norm = Math.sqrt(normSq);
    if (norm < 1e-15) {
      setF64(taus, k, 0.0);
      continue;
    }
    const x0 = getF64(v, k);
    const sign: f64 = x0 >= 0.0 ? 1.0 : -1.0;
    const alpha = -sign * norm;
    const v0 = x0 - alpha;
    setF64(v, k, 1.0);
    let vNormSq: f64 = 1.0;
    for (let i: i32 = k + 1; i < m; i++) {
      const vi = getF64(v, i) / v0;
      setF64(v, i, vi);
      vNormSq += vi * vi;
    }
    const tau = 2.0 / vNormSq;
    setF64(taus, k, tau);
    // Save Householder vector column k in vs
    for (let i: i32 = k; i < m; i++) {
      setF64(vs, i * n + k, getF64(v, i));
    }

    // Apply reflector H = I - tau * v * v^T from left to A[k..m, k..n]
    setF64(a, k * n + k, alpha);
    for (let i: i32 = k + 1; i < m; i++) setF64(a, i * n + k, 0.0);

    for (let j: i32 = k + 1; j < n; j++) {
      let dot: f64 = 0.0;
      for (let i: i32 = k; i < m; i++) {
        dot += getF64(v, i) * getF64(a, i * n + j);
      }
      const scale = tau * dot;
      for (let i: i32 = k; i < m; i++) {
        setF64(a, i * n + j, getF64(a, i * n + j) - scale * getF64(v, i));
      }
    }
  }

  // Copy upper-triangular R (n x n)
  vecZero(rOut, n * n);
  for (let i: i32 = 0; i < n; i++) {
    for (let j: i32 = i; j < n; j++) {
      setF64(rOut, i * n + j, getF64(a, i * n + j));
    }
  }

  // Accumulate Q (m x n) backwards from I_{m x n}
  vecZero(qOut, m * n);
  for (let i: i32 = 0; i < n; i++) setF64(qOut, i * n + i, 1.0);

  for (let k: i32 = n - 1; k >= 0; k--) {
    const tau = getF64(taus, k);
    if (tau == 0.0) continue;
    for (let j: i32 = k; j < n; j++) {
      let dot: f64 = 0.0;
      for (let i: i32 = k; i < m; i++) {
        dot += getF64(vs, i * n + k) * getF64(qOut, i * n + j);
      }
      const scale = tau * dot;
      for (let i: i32 = k; i < m; i++) {
        setF64(qOut, i * n + j, getF64(qOut, i * n + j) - scale * getF64(vs, i * n + k));
      }
    }
  }

  arenaRestore(mark);
}

// --- Upper Hessenberg Reduction + Implicit Francis Real Schur QR ---
// Reduces H (n x n) in-place to quasi-upper-triangular real Schur form, accumulating Q (n x n).
export function hessenbergReduce(h: usize, q: usize, n: i32): void {
  const mark = arenaSave();
  const v = arenaAllocF64(n);
  matIdentity(q, n);

  for (let k: i32 = 0; k < n - 2; k++) {
    let normSq: f64 = 0.0;
    for (let i: i32 = k + 1; i < n; i++) {
      const val = getF64(h, i * n + k);
      setF64(v, i, val);
      normSq += val * val;
    }
    const norm = Math.sqrt(normSq);
    if (norm < 1e-15) continue;

    const x0 = getF64(v, k + 1);
    const sign: f64 = x0 >= 0.0 ? 1.0 : -1.0;
    const alpha = -sign * norm;
    const v0 = x0 - alpha;
    setF64(v, k + 1, 1.0);
    let vNormSq: f64 = 1.0;
    for (let i: i32 = k + 2; i < n; i++) {
      const vi = getF64(v, i) / v0;
      setF64(v, i, vi);
      vNormSq += vi * vi;
    }
    const tau = 2.0 / vNormSq;

    // Left multiply: H[k+1..n, k..n] = (I - tau v v^T) H[k+1..n, k..n]
    setF64(h, (k + 1) * n + k, alpha);
    for (let i: i32 = k + 2; i < n; i++) setF64(h, i * n + k, 0.0);
    for (let j: i32 = k + 1; j < n; j++) {
      let dot: f64 = 0.0;
      for (let i: i32 = k + 1; i < n; i++) dot += getF64(v, i) * getF64(h, i * n + j);
      const s = tau * dot;
      for (let i: i32 = k + 1; i < n; i++) {
        setF64(h, i * n + j, getF64(h, i * n + j) - s * getF64(v, i));
      }
    }

    // Right multiply: H[0..n, k+1..n] = H[0..n, k+1..n] (I - tau v v^T)
    const vTail = v + ((<usize>(k + 1)) << 3);
    const tailLen = n - (k + 1);
    for (let i: i32 = 0; i < n; i++) {
      const rowTail = h + ((<usize>(i * n + k + 1)) << 3);
      const dot = vecDot(rowTail, vTail, tailLen);
      vecAxpy(rowTail, vTail, -tau * dot, tailLen);
    }

    // Accumulate Q = Q (I - tau v v^T)
    for (let i: i32 = 0; i < n; i++) {
      const qTail = q + ((<usize>(i * n + k + 1)) << 3);
      const dot = vecDot(qTail, vTail, tailLen);
      vecAxpy(qTail, vTail, -tau * dot, tailLen);
    }
  }

  arenaRestore(mark);
}

// Apply 3x3 (or 2x2) Householder reflector from left/right during Francis bulge chasing
function applyHouse3Left(h: usize, n: i32, r0: i32, colStart: i32, p: f64, qv: f64, r: f64, is3: bool): void {
  let normSq = p * p + qv * qv + (is3 ? r * r : 0.0);
  if (normSq < 1e-30) return;
  const norm = Math.sqrt(normSq);
  const v0 = p + (p >= 0.0 ? norm : -norm);
  if (Math.abs(v0) < 1e-30) return;
  const u1 = qv / v0;
  const u2 = is3 ? r / v0 : 0.0;
  const tau = 2.0 / (1.0 + u1 * u1 + u2 * u2);

  for (let j: i32 = colStart; j < n; j++) {
    const h0 = getF64(h, r0 * n + j);
    const h1 = getF64(h, (r0 + 1) * n + j);
    const h2 = is3 ? getF64(h, (r0 + 2) * n + j) : 0.0;
    const dot = tau * (h0 + u1 * h1 + u2 * h2);
    setF64(h, r0 * n + j, h0 - dot);
    setF64(h, (r0 + 1) * n + j, h1 - dot * u1);
    if (is3) setF64(h, (r0 + 2) * n + j, h2 - dot * u2);
  }
}

function applyHouse3Right(m: usize, n: i32, c0: i32, rowEnd: i32, p: f64, qv: f64, r: f64, is3: bool): void {
  let normSq = p * p + qv * qv + (is3 ? r * r : 0.0);
  if (normSq < 1e-30) return;
  const norm = Math.sqrt(normSq);
  const v0 = p + (p >= 0.0 ? norm : -norm);
  if (Math.abs(v0) < 1e-30) return;
  const u1 = qv / v0;
  const u2 = is3 ? r / v0 : 0.0;
  const tau = 2.0 / (1.0 + u1 * u1 + u2 * u2);

  for (let i: i32 = 0; i < rowEnd; i++) {
    const row = i * n;
    const m0 = getF64(m, row + c0);
    const m1 = getF64(m, row + c0 + 1);
    const m2 = is3 ? getF64(m, row + c0 + 2) : 0.0;
    const dot = tau * (m0 + u1 * m1 + u2 * m2);
    setF64(m, row + c0, m0 - dot);
    setF64(m, row + c0 + 1, m1 - dot * u1);
    if (is3) setF64(m, row + c0 + 2, m2 - dot * u2);
  }
}

// Francis implicit double-shift QR algorithm to Real Schur form. Returns total QR iterations.
export function schurFrancisQr(h: usize, q: usize, n: i32): i32 {
  hessenbergReduce(h, q, n);
  const eps: f64 = 1e-13;
  let hi: i32 = n - 1;
  let totalIters: i32 = 0;
  let iterOnBlock: i32 = 0;

  while (hi >= 1 && totalIters < n * 40) {
    // Check deflation from bottom up
    let lo: i32 = hi;
    while (lo > 0) {
      const sub = Math.abs(getF64(h, lo * n + (lo - 1)));
      const scale = Math.abs(getF64(h, (lo - 1) * n + (lo - 1))) + Math.abs(getF64(h, lo * n + lo));
      if (sub <= eps * (scale > 1e-12 ? scale : 1.0)) {
        setF64(h, lo * n + (lo - 1), 0.0);
        break;
      }
      lo--;
    }

    if (lo == hi) {
      hi--;
      iterOnBlock = 0;
      continue;
    }
    if (lo == hi - 1) {
      // 2x2 block: check if real eigenvalues can split, else leave as 2x2 Schur block
      const a = getF64(h, lo * n + lo);
      const b = getF64(h, lo * n + hi);
      const c = getF64(h, hi * n + lo);
      const d = getF64(h, hi * n + hi);
      const disc = (a - d) * (a - d) + 4.0 * b * c;
      if (disc < 0.0) {
        hi -= 2;
        iterOnBlock = 0;
        continue;
      }
    }

    iterOnBlock++;
    totalIters++;

    // Francis double shift from bottom-right 2x2 block (with exceptional shift if stagnant)
    let tr: f64;
    let det: f64;
    if (iterOnBlock % 10 == 0) {
      const s = Math.abs(getF64(h, hi * n + (hi - 1))) +
        (hi >= 2 ? Math.abs(getF64(h, (hi - 1) * n + (hi - 2))) : 0.0);
      tr = 1.5 * s;
      det = 0.5625 * s * s;
    } else {
      const a11 = getF64(h, (hi - 1) * n + (hi - 1));
      const a12 = getF64(h, (hi - 1) * n + hi);
      const a21 = getF64(h, hi * n + (hi - 1));
      const a22 = getF64(h, hi * n + hi);
      tr = a11 + a22;
      det = a11 * a22 - a12 * a21;
    }

    // First column of M = H^2 - tr * H + det * I
    const h00 = getF64(h, lo * n + lo);
    const h01 = getF64(h, lo * n + (lo + 1));
    const h10 = getF64(h, (lo + 1) * n + lo);
    const h11 = getF64(h, (lo + 1) * n + (lo + 1));
    let p = h00 * h00 + h01 * h10 - tr * h00 + det;
    let qv = h10 * (h00 + h11 - tr);
    let r: f64 = lo + 2 <= hi ? h10 * getF64(h, (lo + 2) * n + (lo + 1)) : 0.0;

    // Chase bulge down from lo to hi - 1
    for (let k: i32 = lo; k <= hi - 1; k++) {
      const is3 = k < hi - 1;
      const colStart = k > lo ? k - 1 : lo;
      applyHouse3Left(h, n, k, colStart, p, qv, r, is3);
      const rowEnd = k + 3 < hi + 1 ? k + 3 : hi + 1;
      applyHouse3Right(h, n, k, rowEnd, p, qv, r, is3);
      applyHouse3Right(q, n, k, n, p, qv, r, is3);

      if (k < hi - 1) {
        p = getF64(h, (k + 1) * n + k);
        qv = getF64(h, (k + 2) * n + k);
        r = k + 3 <= hi ? getF64(h, (k + 3) * n + k) : 0.0;
      }
    }
  }
  return totalIters;
}

// --- One-Sided Jacobi SVD for A (m x n, m >= n) ---
// Outputs U (m x n), S (n), V (n x n) such that A ~= U * diag(S) * V^T, S descending.
export function jacobiSvd(aIn: usize, uOut: usize, sOut: usize, vOut: usize, m: i32, n: i32, maxSweeps: i32): i32 {
  const mark = arenaSave();
  // Store U transposed as n rows of length m so columns of U are contiguous for f64x2 SIMD!
  const uT = arenaAllocF64(n * m);
  const vT = arenaAllocF64(n * n);
  for (let i: i32 = 0; i < m; i++) {
    for (let j: i32 = 0; j < n; j++) {
      setF64(uT, j * m + i, getF64(aIn, i * n + j));
    }
  }
  matIdentity(vT, n);

  let sweepsDone: i32 = 0;
  for (let sweep: i32 = 0; sweep < maxSweeps; sweep++) {
    sweepsDone = sweep + 1;
    let converged = true;

    for (let p: i32 = 0; p < n - 1; p++) {
      const uP = uT + ((<usize>(p * m)) << 3);
      const vP = vT + ((<usize>(p * n)) << 3);
      for (let q: i32 = p + 1; q < n; q++) {
        const uQ = uT + ((<usize>(q * m)) << 3);
        const vQ = vT + ((<usize>(q * n)) << 3);

        const alpha = vecDot(uP, uP, m);
        const beta = vecDot(uQ, uQ, m);
        const gamma = vecDot(uP, uQ, m);

        if (Math.abs(gamma) <= 1e-13 * Math.sqrt(alpha * beta + 1e-30)) continue;
        converged = false;

        const zeta = (beta - alpha) / (2.0 * gamma);
        const sign: f64 = zeta >= 0.0 ? 1.0 : -1.0;
        const t = sign / (Math.abs(zeta) + Math.sqrt(1.0 + zeta * zeta));
        const c = 1.0 / Math.sqrt(1.0 + t * t);
        const s = c * t;

        // Rotate contiguous rows uP, uQ with f64x2 SIMD
        const vc = f64x2.splat(c);
        const vs = f64x2.splat(s);
        let k: i32 = 0;
        const m2 = m & ~1;
        for (; k < m2; k += 2) {
          const off = (<usize>k) << 3;
          const xp = v128.load(uP + off);
          const xq = v128.load(uQ + off);
          v128.store(uP + off, f64x2.sub(f64x2.mul(vc, xp), f64x2.mul(vs, xq)));
          v128.store(uQ + off, f64x2.add(f64x2.mul(vs, xp), f64x2.mul(vc, xq)));
        }
        if (k < m) {
          const off = (<usize>k) << 3;
          const xp = load<f64>(uP + off);
          const xq = load<f64>(uQ + off);
          store<f64>(uP + off, c * xp - s * xq);
          store<f64>(uQ + off, s * xp + c * xq);
        }

        // Rotate contiguous rows vP, vQ with f64x2 SIMD
        k = 0;
        const n2 = n & ~1;
        for (; k < n2; k += 2) {
          const off = (<usize>k) << 3;
          const yp = v128.load(vP + off);
          const yq = v128.load(vQ + off);
          v128.store(vP + off, f64x2.sub(f64x2.mul(vc, yp), f64x2.mul(vs, yq)));
          v128.store(vQ + off, f64x2.add(f64x2.mul(vs, yp), f64x2.mul(vc, yq)));
        }
        if (k < n) {
          const off = (<usize>k) << 3;
          const yp = load<f64>(vP + off);
          const yq = load<f64>(vQ + off);
          store<f64>(vP + off, c * yp - s * yq);
          store<f64>(vQ + off, s * yp + c * yq);
        }
      }
    }
    if (converged) break;
  }

  // Extract singular values and sort descending
  const order = arenaAllocI32(n);
  for (let j: i32 = 0; j < n; j++) {
    const uRow = uT + ((<usize>(j * m)) << 3);
    setF64(sOut, j, vecNorm2(uRow, m));
    setI32(order, j, j);
  }
  for (let i: i32 = 0; i < n - 1; i++) {
    let best = i;
    let bestVal = getF64(sOut, i);
    for (let j: i32 = i + 1; j < n; j++) {
      const v = getF64(sOut, j);
      if (v > bestVal) {
        bestVal = v;
        best = j;
      }
    }
    if (best != i) {
      setF64(sOut, best, getF64(sOut, i));
      setF64(sOut, i, bestVal);
      const tmp = getI32(order, i);
      setI32(order, i, getI32(order, best));
      setI32(order, best, tmp);
    }
  }

  // Write normalized U (m x n) and V (n x n) in sorted order
  for (let col: i32 = 0; col < n; col++) {
    const srcCol = getI32(order, col);
    const sigma = getF64(sOut, col);
    const invSigma = sigma > 1e-15 ? 1.0 / sigma : 0.0;
    for (let i: i32 = 0; i < m; i++) {
      setF64(uOut, i * n + col, getF64(uT, srcCol * m + i) * invSigma);
    }
    for (let i: i32 = 0; i < n; i++) {
      setF64(vOut, i * n + col, getF64(vT, srcCol * n + i));
    }
  }

  arenaRestore(mark);
  return sweepsDone;
}

// Compute Frobenius norm of A - B (m x n)
export function frobeniusDiff(a: usize, b: usize, count: i32): f64 {
  let acc = f64x2.splat(0.0);
  let i: i32 = 0;
  const limit = count & ~1;
  for (; i < limit; i += 2) {
    const off = (<usize>i) << 3;
    const d = f64x2.sub(v128.load(a + off), v128.load(b + off));
    acc = f64x2.add(acc, f64x2.mul(d, d));
  }
  let sum = f64x2.extract_lane(acc, 0) + f64x2.extract_lane(acc, 1);
  if (i < count) {
    const d = getF64(a, i) - getF64(b, i);
    sum += d * d;
  }
  return Math.sqrt(sum);
}

// Helper: verify ||A x - b||_2
export function linearResidualNorm(a: usize, x: usize, b: usize, n: i32): f64 {
  const mark = arenaSave();
  const r = arenaAllocF64(n);
  matVec(r, a, x, n, n);
  vecAxpy(r, b, -1.0, n);
  const res = vecNorm2(r, n);
  arenaRestore(mark);
  return res;
}

// Helper: compute orthogonality error ||Q^T Q - I||_F for Q (m x n)
export function orthoError(q: usize, m: i32, n: i32): f64 {
  let errSq: f64 = 0.0;
  for (let i: i32 = 0; i < n; i++) {
    for (let j: i32 = 0; j < n; j++) {
      let dot: f64 = 0.0;
      for (let k: i32 = 0; k < m; k++) {
        dot += getF64(q, k * n + i) * getF64(q, k * n + j);
      }
      const target: f64 = i == j ? 1.0 : 0.0;
      const d = dot - target;
      errSq += d * d;
    }
  }
  return Math.sqrt(errSq);
}

// Helper: verify Schur equivalence ||Q^T A Q - S||_F
export function schurEquivError(aOrig: usize, q: usize, s: usize, n: i32): f64 {
  const mark = arenaSave();
  const aq = arenaAllocF64(n * n);
  const qs = arenaAllocF64(n * n);
  matMul(aq, aOrig, q, n, n, n);
  matMul(qs, q, s, n, n, n);
  const err = frobeniusDiff(aq, qs, n * n);
  arenaRestore(mark);
  return err;
}
