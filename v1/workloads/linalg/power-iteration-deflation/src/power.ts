// Power iteration with sequential Hotelling deflation over static linear memory.

const ARENA_BYTES: i32 = 128 * 1024;
const arenaBuf: usize = memory.data(ARENA_BYTES);
let arenaOff: usize = 0;

export function arenaReset(): void {
  arenaOff = 0;
}

export function allocF64(count: i32): usize {
  const aligned = (arenaOff + 7) & ~<usize>7;
  const ptr = arenaBuf + aligned;
  arenaOff = aligned + ((<usize>count) << 3);
  return ptr;
}

@inline
export function getF64(ptr: usize, idx: i32): f64 {
  return load<f64>(ptr + ((<usize>idx) << 3));
}

@inline
export function setF64(ptr: usize, idx: i32, val: f64): void {
  store<f64>(ptr + ((<usize>idx) << 3), val);
}

export function matVec(a: usize, x: usize, y: usize, n: i32): void {
  for (let i: i32 = 0; i < n; i++) {
    let s: f64 = 0.0;
    const rowOff = i * n;
    for (let j: i32 = 0; j < n; j++) {
      s += getF64(a, rowOff + j) * getF64(x, j);
    }
    setF64(y, i, s);
  }
}

export function vecDot(a: usize, b: usize, n: i32): f64 {
  let s: f64 = 0.0;
  for (let i: i32 = 0; i < n; i++) {
    s += getF64(a, i) * getF64(b, i);
  }
  return s;
}

export function vecNorm(a: usize, n: i32): f64 {
  return Math.sqrt(vecDot(a, a, n));
}

export function vecNormalize(a: usize, n: i32): f64 {
  const nrm = vecNorm(a, n);
  if (nrm > 1.0e-30) {
    const inv = 1.0 / nrm;
    for (let i: i32 = 0; i < n; i++) {
      setF64(a, i, getF64(a, i) * inv);
    }
  }
  return nrm;
}

export let totalPowerIters: i32 = 0;
export let maxEigenResidual: f64 = 0.0;
export let orthoError: f64 = 0.0;

export function extractTopEigenpairs(
  covOrig: usize,
  covWork: usize,
  eigVals: usize,
  eigVecs: usize, // k x n row-major Krylov/eigenvector list
  n: i32,
  k: i32,
  maxIters: i32,
  tol: f64
): void {
  const nn = n * n;
  for (let i: i32 = 0; i < nn; i++) {
    setF64(covWork, i, getF64(covOrig, i));
  }

  const v = allocF64(n);
  const w = allocF64(n);
  totalPowerIters = 0;

  for (let mode: i32 = 0; mode < k; mode++) {
    // Deterministic initial guess orthogonalized against previously extracted modes
    for (let i: i32 = 0; i < n; i++) {
      const seed = <f64>(((i * 17 + mode * 31 + 5) % 29) - 14) * 0.1 + 0.05;
      setF64(v, i, seed);
    }
    for (let prev: i32 = 0; prev < mode; prev++) {
      const pVec = eigVecs + ((<usize>(prev * n)) << 3);
      const proj = vecDot(v, pVec, n);
      for (let i: i32 = 0; i < n; i++) {
        setF64(v, i, getF64(v, i) - proj * getF64(pVec, i));
      }
    }
    vecNormalize(v, n);

    let prevLambda: f64 = 0.0;
    let curLambda: f64 = 0.0;

    for (let it: i32 = 0; it < maxIters; it++) {
      totalPowerIters += 1;
      matVec(covWork, v, w, n);

      // Re-orthogonalize against previous eigenmodes to prevent ghost eigenvalue drift
      for (let prev: i32 = 0; prev < mode; prev++) {
        const pVec = eigVecs + ((<usize>(prev * n)) << 3);
        const proj = vecDot(w, pVec, n);
        for (let i: i32 = 0; i < n; i++) {
          setF64(w, i, getF64(w, i) - proj * getF64(pVec, i));
        }
      }

      curLambda = vecDot(v, w, n);
      const nrm = vecNormalize(w, n);
      if (nrm <= 1.0e-30) {
        curLambda = 0.0;
        break;
      }

      // Compute residual ||w_new - v||_2 and eigenvalue change
      let diffSq: f64 = 0.0;
      for (let i: i32 = 0; i < n; i++) {
        const d = getF64(w, i) - getF64(v, i);
        diffSq += d * d;
        setF64(v, i, getF64(w, i));
      }

      if (it > 3 && Math.sqrt(diffSq) < tol && Math.abs(curLambda - prevLambda) <= tol * (1.0 + Math.abs(curLambda))) {
        break;
      }
      prevLambda = curLambda;
    }

    // Store eigenpair
    setF64(eigVals, mode, curLambda);
    const dstVec = eigVecs + ((<usize>(mode * n)) << 3);
    for (let i: i32 = 0; i < n; i++) {
      setF64(dstVec, i, getF64(v, i));
    }

    // Hotelling deflation: C_{m+1} = C_m - lambda_m * v_m * v_m^T
    for (let i: i32 = 0; i < n; i++) {
      const vi = getF64(v, i);
      const rowOff = i * n;
      for (let j: i32 = 0; j < n; j++) {
        setF64(covWork, rowOff + j, getF64(covWork, rowOff + j) - curLambda * vi * getF64(v, j));
      }
    }
  }

  // Verify eigenresiduals against original covariance matrix and orthogonality
  let maxRes: f64 = 0.0;
  for (let mode: i32 = 0; mode < k; mode++) {
    const lam = getF64(eigVals, mode);
    const mVec = eigVecs + ((<usize>(mode * n)) << 3);
    matVec(covOrig, mVec, w, n);
    let rSq: f64 = 0.0;
    for (let i: i32 = 0; i < n; i++) {
      const d = getF64(w, i) - lam * getF64(mVec, i);
      rSq += d * d;
    }
    const rel = Math.sqrt(rSq) / (1.0 + Math.abs(lam));
    if (rel > maxRes) maxRes = rel;
  }
  maxEigenResidual = maxRes;

  let orthSq: f64 = 0.0;
  for (let a: i32 = 0; a < k; a++) {
    const va = eigVecs + ((<usize>(a * n)) << 3);
    for (let b: i32 = 0; b < k; b++) {
      const vb = eigVecs + ((<usize>(b * n)) << 3);
      const d = vecDot(va, vb, n) - (a == b ? 1.0 : 0.0);
      orthSq += d * d;
    }
  }
  orthoError = Math.sqrt(orthSq);
}
