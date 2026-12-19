import {
  allocF64,
  arenaReset,
  extractTopEigenpairs,
  getF64,
  maxEigenResidual,
  orthoError,
  setF64,
  totalPowerIters,
} from "./power";

@inline
function mix64(h: u64, v: u64): u64 {
  let x = h ^ (v + 0x9e3779b97f4a7c15);
  x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9;
  x = (x ^ (x >> 27)) * 0x94d049bb133111eb;
  return x ^ (x >> 31);
}

@inline
function quantizeHash(h: u64, v: f64, scale: f64): u64 {
  const clean = v == 0.0 ? 0.0 : v;
  let scaled = clean * scale;
  if (scaled > 9.0e15) scaled = 9.0e15;
  if (scaled < -9.0e15) scaled = -9.0e15;
  const q: i64 = <i64>Math.round(scaled);
  return mix64(h, <u64>q);
}

let rngState: u64 = 0;

@inline
function nextRandSigned(): f64 {
  rngState += 0x9e3779b97f4a7c15;
  let z = rngState;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  z = z ^ (z >> 31);
  return 2.0 * (<f64>(z >> 11) * (1.0 / 9007199254740992.0)) - 1.0;
}

// Builds a sample covariance matrix C = (1 / m) * X^T * X with dominant factor structure
function buildFactorCovariance(cov: usize, n: i32, m: i32, kFactors: i32): f64 {
  const x = allocF64(m * n);
  const loadings = allocF64(kFactors * n);

  for (let f: i32 = 0; f < kFactors; f++) {
    const amp = 2.4 / (1.0 + 0.35 * <f64>f);
    for (let j: i32 = 0; j < n; j++) {
      setF64(loadings, f * n + j, amp * nextRandSigned());
    }
  }

  for (let s: i32 = 0; s < m; s++) {
    const rowOff = s * n;
    for (let j: i32 = 0; j < n; j++) {
      setF64(x, rowOff + j, 0.12 * nextRandSigned());
    }
    for (let f: i32 = 0; f < kFactors; f++) {
      const score = nextRandSigned();
      for (let j: i32 = 0; j < n; j++) {
        setF64(x, rowOff + j, getF64(x, rowOff + j) + score * getF64(loadings, f * n + j));
      }
    }
  }

  // Center columns
  for (let j: i32 = 0; j < n; j++) {
    let mean: f64 = 0.0;
    for (let s: i32 = 0; s < m; s++) {
      mean += getF64(x, s * n + j);
    }
    mean /= <f64>m;
    for (let s: i32 = 0; s < m; s++) {
      setF64(x, s * n + j, getF64(x, s * n + j) - mean);
    }
  }

  const invM = 1.0 / <f64>m;
  let trace: f64 = 0.0;
  for (let i: i32 = 0; i < n; i++) {
    for (let j: i32 = i; j < n; j++) {
      let dot: f64 = 0.0;
      for (let s: i32 = 0; s < m; s++) {
        dot += getF64(x, s * n + i) * getF64(x, s * n + j);
      }
      const c = dot * invM;
      setF64(cov, i * n + j, c);
      setF64(cov, j * n + i, c);
      if (i == j) trace += c;
    }
  }
  return trace;
}

function runSuiteCase(n: i32, m: i32, k: i32, acc: u64): u64 {
  const covOrig = allocF64(n * n);
  const covWork = allocF64(n * n);
  const eigVals = allocF64(k);
  const eigVecs = allocF64(k * n);

  const trace = buildFactorCovariance(covOrig, n, m, k);
  extractTopEigenpairs(covOrig, covWork, eigVals, eigVecs, n, k, 240, 1.0e-10);

  if (maxEigenResidual > 1.0e-4 || orthoError > 1.0e-8) {
    return 0xBAD20001;
  }

  let captured: f64 = 0.0;
  let h = acc;
  h = mix64(h, <u64>totalPowerIters);
  h = quantizeHash(h, maxEigenResidual, 1.0e9);
  h = quantizeHash(h, orthoError, 1.0e11);

  for (let j: i32 = 0; j < k; j++) {
    const lam = getF64(eigVals, j);
    captured += lam;
    h = quantizeHash(h, lam, 1.0e6);
    // Canonicalize sign of eigenvector via first large component before hashing
    let sign: f64 = 1.0;
    for (let i: i32 = 0; i < n; i++) {
      const v = getF64(eigVecs, j * n + i);
      if (Math.abs(v) > 0.05) {
        sign = v >= 0.0 ? 1.0 : -1.0;
        break;
      }
    }
    for (let i: i32 = 0; i < n; i += 4) {
      h = quantizeHash(h, sign * getF64(eigVecs, j * n + i), 1.0e6);
    }
  }

  const explainedRatio = trace > 0.0 ? captured / trace : 0.0;
  h = quantizeHash(h, explainedRatio, 1.0e8);
  return h;
}

export function benchmark(): u64 {
  arenaReset();
  rngState = 0x504F5745_52444546;
  let acc: u64 = 0xcbf29ce484222325;

  acc = runSuiteCase(32, 64, 8, acc);
  if (acc == 0xBAD20001) return acc;

  acc = runSuiteCase(24, 48, 6, acc);
  if (acc == 0xBAD20001) return acc;

  return acc;
}
