import {
  A_FACT_PTR,
  B_VEC_PTR,
  PIVOT_PTR,
  TMP_VEC_PTR,
  X_VEC_PTR,
  cLoadIm,
  cLoadRe,
  cStore,
  matOff,
  simdHermitianSubRank1,
} from "./arena";

// Optimal Bunch-Kaufman pivot threshold: (1 + sqrt(17)) / 8
const BK_ALPHA: f64 = 0.6403882032022076;

@inline
function cAbs(re: f64, im: f64): f64 {
  return Math.hypot(re, im);
}

/**
 * Symmetrically swaps row/col `p` and `q` in full Hermitian matrix A[0..n, 0..n].
 * Since A is maintained Hermitian (A[i,j] = conj(A[j,i])), swapping both rows
 * and columns preserves Hermitian symmetry across the entire matrix.
 */
function swapHermitianRowsCols(n: i32, p: i32, q: i32): void {
  if (p == q) return;
  // Swap rows p and q
  for (let j: i32 = 0; j < n; j++) {
    const offP = A_FACT_PTR + matOff(n, p, j);
    const offQ = A_FACT_PTR + matOff(n, q, j);
    const vp = v128.load(offP);
    const vq = v128.load(offQ);
    v128.store(offP, vq);
    v128.store(offQ, vp);
  }
  // Swap cols p and q
  for (let i: i32 = 0; i < n; i++) {
    const offP = A_FACT_PTR + matOff(n, i, p);
    const offQ = A_FACT_PTR + matOff(n, i, q);
    const vp = v128.load(offP);
    const vq = v128.load(offQ);
    v128.store(offP, vq);
    v128.store(offQ, vp);
  }
  // Diagonal entries must remain strictly real
  store<f64>(A_FACT_PTR + matOff(n, p, p) + 8, 0.0);
  store<f64>(A_FACT_PTR + matOff(n, q, q) + 8, 0.0);
}

/**
 * Factors Hermitian indefinite matrix A in A_FACT_PTR into P * L * D * L^H * P^T
 * using Bunch-Kaufman partial pivoting.
 * Stores unit lower-triangular multipliers L in lower part, 1x1/2x2 D blocks on diagonal,
 * and pivot descriptors in PIVOT_PTR:
 *   ipiv[k] > 0  => 1x1 pivot after swapping k <-> (ipiv[k] - 1)
 *   ipiv[k] < 0  => 2x2 pivot (k, k+1) after swapping (k+1) <-> (-ipiv[k] - 1), ipiv[k+1] = ipiv[k]
 */
export function factorHermitianBK(n: i32): i32 {
  let k: i32 = 0;
  let twoByTwoCount: i32 = 0;

  while (k < n) {
    let kstep: i32 = 1;
    let kp: i32 = k;

    // Diagonal A[k,k] is real
    const absAkk = Math.abs(load<f64>(A_FACT_PTR + matOff(n, k, k)));

    // Find largest off-diagonal in column k below k
    let colMax: f64 = 0.0;
    let imax: i32 = k;
    for (let i: i32 = k + 1; i < n; i++) {
      const off = A_FACT_PTR + matOff(n, i, k);
      const v = cAbs(load<f64>(off), load<f64>(off + 8));
      if (v > colMax) {
        colMax = v;
        imax = i;
      }
    }

    if (Math.max(absAkk, colMax) < 1e-30) {
      store<i32>(PIVOT_PTR + <usize>(k << 2), k + 1);
      k += 1;
      continue;
    }

    if (absAkk >= BK_ALPHA * colMax) {
      kp = k;
      kstep = 1;
    } else {
      // Find largest off-diagonal in row/col `imax` among indices >= k (excluding imax)
      let rowMax: f64 = 0.0;
      for (let j: i32 = k; j < imax; j++) {
        const off = A_FACT_PTR + matOff(n, imax, j);
        const v = cAbs(load<f64>(off), load<f64>(off + 8));
        if (v > rowMax) rowMax = v;
      }
      for (let i: i32 = imax + 1; i < n; i++) {
        const off = A_FACT_PTR + matOff(n, i, imax);
        const v = cAbs(load<f64>(off), load<f64>(off + 8));
        if (v > rowMax) rowMax = v;
      }

      const absAimax = Math.abs(load<f64>(A_FACT_PTR + matOff(n, imax, imax)));

      if (absAkk * rowMax >= BK_ALPHA * colMax * colMax) {
        kp = k;
        kstep = 1;
      } else if (absAimax >= BK_ALPHA * rowMax) {
        kp = imax;
        kstep = 1;
      } else {
        kp = imax;
        kstep = 2;
      }
    }

    const kk = k + kstep - 1;
    if (kp != kk) {
      swapHermitianRowsCols(n, kk, kp);
    }

    if (kstep == 1) {
      store<i32>(PIVOT_PTR + <usize>(k << 2), kp + 1);

      const dRe = load<f64>(A_FACT_PTR + matOff(n, k, k));
      const invD: f64 = 1.0 / dRe;

      // Update trailing Hermitian submatrix A[k+1..n, k+1..n]
      // Note: A[i,j] -= A[i,k] * conj(A[j,k] / d) = (A[i,k] / d) * conj(A[j,k])
      for (let i: i32 = k + 1; i < n; i++) {
        const ikOff = A_FACT_PTR + matOff(n, i, k);
        const lRe = load<f64>(ikOff) * invD;
        const lIm = load<f64>(ikOff + 8) * invD;
        // Wait until after trailing update to overwrite A[i, k] with L[i, k]
        const wOff = TMP_VEC_PTR + <usize>(i << 4);
        store<f64>(wOff, lRe);
        store<f64>(wOff + 8, lIm);
      }

      for (let i: i32 = k + 1; i < n; i++) {
        const aikOff = A_FACT_PTR + matOff(n, i, k);
        const wOff = TMP_VEC_PTR + <usize>(i << 4);
        const rowIOff = A_FACT_PTR + matOff(n, i, 0);
        const rowKOff = TMP_VEC_PTR;
        // A[i, j] -= A[i, k] * conj(L[j, k]) for j in [k+1, i+1)
        simdHermitianSubRank1(
          rowIOff,
          rowKOff,
          k + 1,
          i + 1,
          load<f64>(aikOff),
          load<f64>(aikOff + 8)
        );
        // Keep diagonal strictly real
        store<f64>(A_FACT_PTR + matOff(n, i, i) + 8, 0.0);
        // Store multiplier L[i, k]
        store<f64>(aikOff, load<f64>(wOff));
        store<f64>(aikOff + 8, load<f64>(wOff + 8));
      }
      // Mirror upper triangle of trailing submatrix for clean symmetric pivot swaps later
      for (let i: i32 = k + 1; i < n; i++) {
        for (let j: i32 = k + 1; j < i; j++) {
          const lo = A_FACT_PTR + matOff(n, i, j);
          const hi = A_FACT_PTR + matOff(n, j, i);
          store<f64>(hi, load<f64>(lo));
          store<f64>(hi + 8, -load<f64>(lo + 8));
        }
      }
    } else {
      twoByTwoCount++;
      const pivTag = -(kp + 1);
      store<i32>(PIVOT_PTR + <usize>(k << 2), pivTag);
      store<i32>(PIVOT_PTR + <usize>((k + 1) << 2), pivTag);

      // 2x2 Hermitian block D = [[d00, conj(d10)], [d10, d11]]
      const d00 = load<f64>(A_FACT_PTR + matOff(n, k, k));
      const d11 = load<f64>(A_FACT_PTR + matOff(n, k + 1, k + 1));
      const d10Off = A_FACT_PTR + matOff(n, k + 1, k);
      const d10Re = load<f64>(d10Off);
      const d10Im = load<f64>(d10Off + 8);

      const det = d00 * d11 - (d10Re * d10Re + d10Im * d10Im);
      const invDet = 1.0 / det;

      // D^{-1} = invDet * [[d11, -conj(d10)], [-d10, d00]]
      const id00 = d11 * invDet;
      const id11 = d00 * invDet;
      const id10Re = -d10Re * invDet;
      const id10Im = -d10Im * invDet;
      const id01Re = -d10Re * invDet;
      const id01Im = d10Im * invDet; // -conj(d10) * invDet

      // Compute L[i, k] and L[i, k+1] into TMP_VEC_PTR (2 slots per i: store L[i,k] in TMP, L[i,k+1] in X_VEC_PTR temporarily)
      for (let i: i32 = k + 2; i < n; i++) {
        const a0Off = A_FACT_PTR + matOff(n, i, k);
        const a1Off = A_FACT_PTR + matOff(n, i, k + 1);
        const a0r = load<f64>(a0Off);
        const a0i = load<f64>(a0Off + 8);
        const a1r = load<f64>(a1Off);
        const a1i = load<f64>(a1Off + 8);

        // L[i, k] = a0 * id00 + a1 * id10
        const l0r = a0r * id00 + (a1r * id10Re - a1i * id10Im);
        const l0i = a0i * id00 + (a1r * id10Im + a1i * id10Re);
        // L[i, k+1] = a0 * id01 + a1 * id11
        const l1r = (a0r * id01Re - a0i * id01Im) + a1r * id11;
        const l1i = (a0r * id01Im + a0i * id01Re) + a1i * id11;

        cStore(TMP_VEC_PTR, i, l0r, l0i);
        cStore(X_VEC_PTR, i, l1r, l1i);
      }

      // Update trailing submatrix A[i, j] -= A[i, k]*conj(L[j, k]) + A[i, k+1]*conj(L[j, k+1])
      for (let i: i32 = k + 2; i < n; i++) {
        const a0Off = A_FACT_PTR + matOff(n, i, k);
        const a1Off = A_FACT_PTR + matOff(n, i, k + 1);
        const a0r = load<f64>(a0Off);
        const a0i = load<f64>(a0Off + 8);
        const a1r = load<f64>(a1Off);
        const a1i = load<f64>(a1Off + 8);

        const rowIOff = A_FACT_PTR + matOff(n, i, 0);
        simdHermitianSubRank1(rowIOff, TMP_VEC_PTR, k + 2, i + 1, a0r, a0i);
        simdHermitianSubRank1(rowIOff, X_VEC_PTR, k + 2, i + 1, a1r, a1i);
        store<f64>(A_FACT_PTR + matOff(n, i, i) + 8, 0.0);

        store<f64>(a0Off, cLoadRe(TMP_VEC_PTR, i));
        store<f64>(a0Off + 8, cLoadIm(TMP_VEC_PTR, i));
        store<f64>(a1Off, cLoadRe(X_VEC_PTR, i));
        store<f64>(a1Off + 8, cLoadIm(X_VEC_PTR, i));
      }

      for (let i: i32 = k + 2; i < n; i++) {
        for (let j: i32 = k + 2; j < i; j++) {
          const lo = A_FACT_PTR + matOff(n, i, j);
          const hi = A_FACT_PTR + matOff(n, j, i);
          store<f64>(hi, load<f64>(lo));
          store<f64>(hi + 8, -load<f64>(lo + 8));
        }
      }
    }

    k += kstep;
  }

  return twoByTwoCount;
}

/**
 * Solves P * L * D * L^H * P^T * x = b using factored A_FACT_PTR and PIVOT_PTR.
 */
export function solveHermitianBK(n: i32): void {
  // Copy b into x
  memory.copy(X_VEC_PTR, B_VEC_PTR, <usize>(n << 4));

  // 1. Forward solve: L * y = P * b (applying permutations inline)
  let k: i32 = 0;
  while (k < n) {
    const p = load<i32>(PIVOT_PTR + <usize>(k << 2));
    if (p > 0) {
      const kp = p - 1;
      if (kp != k) {
        const xr = cLoadRe(X_VEC_PTR, k);
        const xi = cLoadIm(X_VEC_PTR, k);
        cStore(X_VEC_PTR, k, cLoadRe(X_VEC_PTR, kp), cLoadIm(X_VEC_PTR, kp));
        cStore(X_VEC_PTR, kp, xr, xi);
      }
      const xkRe = cLoadRe(X_VEC_PTR, k);
      const xkIm = cLoadIm(X_VEC_PTR, k);
      for (let i: i32 = k + 1; i < n; i++) {
        const lOff = A_FACT_PTR + matOff(n, i, k);
        const lr = load<f64>(lOff);
        const li = load<f64>(lOff + 8);
        const xiOff = X_VEC_PTR + <usize>(i << 4);
        store<f64>(xiOff, load<f64>(xiOff) - (lr * xkRe - li * xkIm));
        store<f64>(xiOff + 8, load<f64>(xiOff + 8) - (lr * xkIm + li * xkRe));
      }
      k += 1;
    } else {
      const kp = -p - 1;
      if (kp != k + 1) {
        const xr = cLoadRe(X_VEC_PTR, k + 1);
        const xi = cLoadIm(X_VEC_PTR, k + 1);
        cStore(X_VEC_PTR, k + 1, cLoadRe(X_VEC_PTR, kp), cLoadIm(X_VEC_PTR, kp));
        cStore(X_VEC_PTR, kp, xr, xi);
      }
      const x0Re = cLoadRe(X_VEC_PTR, k);
      const x0Im = cLoadIm(X_VEC_PTR, k);
      const x1Re = cLoadRe(X_VEC_PTR, k + 1);
      const x1Im = cLoadIm(X_VEC_PTR, k + 1);
      for (let i: i32 = k + 2; i < n; i++) {
        const l0Off = A_FACT_PTR + matOff(n, i, k);
        const l1Off = A_FACT_PTR + matOff(n, i, k + 1);
        const l0r = load<f64>(l0Off);
        const l0i = load<f64>(l0Off + 8);
        const l1r = load<f64>(l1Off);
        const l1i = load<f64>(l1Off + 8);
        const xiOff = X_VEC_PTR + <usize>(i << 4);
        const dr = (l0r * x0Re - l0i * x0Im) + (l1r * x1Re - l1i * x1Im);
        const di = (l0r * x0Im + l0i * x0Re) + (l1r * x1Im + l1i * x1Re);
        store<f64>(xiOff, load<f64>(xiOff) - dr);
        store<f64>(xiOff + 8, load<f64>(xiOff + 8) - di);
      }
      k += 2;
    }
  }

  // 2. Diagonal block solve: D * z = y
  k = 0;
  while (k < n) {
    const p = load<i32>(PIVOT_PTR + <usize>(k << 2));
    if (p > 0) {
      const d = load<f64>(A_FACT_PTR + matOff(n, k, k));
      const invD = 1.0 / d;
      cStore(X_VEC_PTR, k, cLoadRe(X_VEC_PTR, k) * invD, cLoadIm(X_VEC_PTR, k) * invD);
      k += 1;
    } else {
      const d00 = load<f64>(A_FACT_PTR + matOff(n, k, k));
      const d11 = load<f64>(A_FACT_PTR + matOff(n, k + 1, k + 1));
      const d10Off = A_FACT_PTR + matOff(n, k + 1, k);
      const d10r = load<f64>(d10Off);
      const d10i = load<f64>(d10Off + 8);
      const det = d00 * d11 - (d10r * d10r + d10i * d10i);
      const invDet = 1.0 / det;

      const y0r = cLoadRe(X_VEC_PTR, k);
      const y0i = cLoadIm(X_VEC_PTR, k);
      const y1r = cLoadRe(X_VEC_PTR, k + 1);
      const y1i = cLoadIm(X_VEC_PTR, k + 1);

      // D^{-1} * [y0; y1] = invDet * [d11*y0 - conj(d10)*y1; -d10*y0 + d00*y1]
      const z0r = (d11 * y0r - (d10r * y1r + d10i * y1i)) * invDet;
      const z0i = (d11 * y0i - (d10r * y1i - d10i * y1r)) * invDet;
      const z1r = (d00 * y1r - (d10r * y0r - d10i * y0i)) * invDet;
      const z1i = (d00 * y1i - (d10r * y0i + d10i * y0r)) * invDet;

      cStore(X_VEC_PTR, k, z0r, z0i);
      cStore(X_VEC_PTR, k + 1, z1r, z1i);
      k += 2;
    }
  }

  // 3. Backward conjugate-transpose solve: L^H * w = z and inverse permutations
  k = n - 1;
  while (k >= 0) {
    const p = load<i32>(PIVOT_PTR + <usize>(k << 2));
    if (p > 0) {
      let xkRe = cLoadRe(X_VEC_PTR, k);
      let xkIm = cLoadIm(X_VEC_PTR, k);
      for (let i: i32 = k + 1; i < n; i++) {
        const lOff = A_FACT_PTR + matOff(n, i, k);
        // conj(L[i, k]) = (lr, -li)
        const lr = load<f64>(lOff);
        const li = -load<f64>(lOff + 8);
        const xir = cLoadRe(X_VEC_PTR, i);
        const xii = cLoadIm(X_VEC_PTR, i);
        xkRe -= lr * xir - li * xii;
        xkIm -= lr * xii + li * xir;
      }
      cStore(X_VEC_PTR, k, xkRe, xkIm);

      const kp = p - 1;
      if (kp != k) {
        cStore(X_VEC_PTR, k, cLoadRe(X_VEC_PTR, kp), cLoadIm(X_VEC_PTR, kp));
        cStore(X_VEC_PTR, kp, xkRe, xkIm);
      }
      k -= 1;
    } else {
      let x0Re = cLoadRe(X_VEC_PTR, k - 1);
      let x0Im = cLoadIm(X_VEC_PTR, k - 1);
      let x1Re = cLoadRe(X_VEC_PTR, k);
      let x1Im = cLoadIm(X_VEC_PTR, k);
      for (let i: i32 = k + 1; i < n; i++) {
        const l0Off = A_FACT_PTR + matOff(n, i, k - 1);
        const l1Off = A_FACT_PTR + matOff(n, i, k);
        const l0r = load<f64>(l0Off);
        const l0i = -load<f64>(l0Off + 8);
        const l1r = load<f64>(l1Off);
        const l1i = -load<f64>(l1Off + 8);
        const xir = cLoadRe(X_VEC_PTR, i);
        const xii = cLoadIm(X_VEC_PTR, i);
        x0Re -= l0r * xir - l0i * xii;
        x0Im -= l0r * xii + l0i * xir;
        x1Re -= l1r * xir - l1i * xii;
        x1Im -= l1r * xii + l1i * xir;
      }
      cStore(X_VEC_PTR, k - 1, x0Re, x0Im);
      cStore(X_VEC_PTR, k, x1Re, x1Im);

      const kp = -p - 1;
      if (kp != k) {
        cStore(X_VEC_PTR, k, cLoadRe(X_VEC_PTR, kp), cLoadIm(X_VEC_PTR, kp));
        cStore(X_VEC_PTR, kp, x1Re, x1Im);
      }
      k -= 2;
    }
  }
}
