import { allocF64, allocI32, arenaReset, getF64, setF64 } from "./arena";
import {
  luFactor,
  matCopy,
  matDiffFrobNorm,
  matFrobNorm,
  matTrace,
} from "./linalg";
import {
  lastDbTotalIters,
  lastSqrtCount,
  matExpPade6,
  matLogPade,
} from "./sqrtm_logm";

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
function nextRandUnit(): f64 {
  rngState += 0x9e3779b97f4a7c15;
  let z = rngState;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  z = z ^ (z >> 31);
  return <f64>(z >> 11) * (1.0 / 9007199254740992.0);
}

@inline
function nextRandSigned(): f64 {
  return 2.0 * nextRandUnit() - 1.0;
}

// Builds a well-scaled SPD matrix A = B^T B + alpha * I
function buildSpdMatrix(a: usize, n: i32, shift: f64): void {
  const b = allocF64(n * n);
  for (let i: i32 = 0; i < n; i++) {
    for (let j: i32 = 0; j < n; j++) {
      setF64(b, i * n + j, 0.25 * nextRandSigned());
    }
  }
  for (let i: i32 = 0; i < n; i++) {
    for (let j: i32 = 0; j < n; j++) {
      let s: f64 = i == j ? shift : 0.0;
      for (let k: i32 = 0; k < n; k++) {
        s += getF64(b, k * n + i) * getF64(b, k * n + j);
      }
      setF64(a, i * n + j, s);
    }
  }
}

// Builds a non-normal matrix with complex eigenvalues in the right half-plane via expm(G)
function buildNonNormalExpMatrix(a: usize, n: i32): void {
  const g = allocF64(n * n);
  for (let i: i32 = 0; i < n; i++) {
    for (let j: i32 = 0; j < n; j++) {
      if (i == j) {
        setF64(g, i * n + j, 0.25 + 0.15 * nextRandSigned());
      } else if (j == i + 1) {
        setF64(g, i * n + j, 0.7 + 0.2 * nextRandSigned());
      } else if (i == j + 1) {
        setF64(g, i * n + j, -0.55 + 0.15 * nextRandSigned());
      } else {
        setF64(g, i * n + j, 0.06 * nextRandSigned());
      }
    }
  }
  matExpPade6(g, a, n);
}

// Builds a strongly scaled 1D/2D diffusion operator A = h^{-2} tridiag(-1, 4, -1)
function buildDiffusionOperator(a: usize, n: i32): void {
  for (let i: i32 = 0; i < n; i++) {
    for (let j: i32 = 0; j < n; j++) {
      let v: f64 = 0.0;
      if (i == j) {
        v = 12.0 + 1.5 * <f64>(i % 5);
      } else if (i == j + 1 || j == i + 1) {
        v = -2.2;
      } else if (i == j + 2 || j == i + 2) {
        v = 0.35;
      }
      setF64(a, i * n + j, v);
    }
  }
}

function runLogmCase(a: usize, n: i32, theta: f64, acc: u64): u64 {
  const logA = allocF64(n * n);
  const expLogA = allocF64(n * n);
  const tmpLu = allocF64(n * n);
  const piv = allocI32(n);

  if (!matLogPade(a, logA, n, theta)) {
    return 0xBAD10001;
  }
  if (!matExpPade6(logA, expLogA, n)) {
    return 0xBAD10002;
  }

  const roundTripErr = matDiffFrobNorm(expLogA, a, n) / matFrobNorm(a, n);
  if (roundTripErr > 1.0e-8) {
    return 0xBAD10003;
  }

  // Trace identity check: Re(tr(log(A))) == log(|det(A)|)
  matCopy(tmpLu, a, n);
  const logDet = luFactor(tmpLu, piv, n);
  const trLog = matTrace(logA, n);
  const traceErr = Math.abs(trLog - logDet);
  if (traceErr > 1.0e-8) {
    return 0xBAD10004;
  }

  let h = acc;
  h = mix64(h, <u64>n);
  h = mix64(h, <u64>lastSqrtCount);
  h = mix64(h, <u64>lastDbTotalIters);
  h = quantizeHash(h, roundTripErr, 1.0e12);
  h = quantizeHash(h, traceErr, 1.0e12);
  h = quantizeHash(h, trLog, 1.0e6);

  const nn = n * n;
  for (let i: i32 = 0; i < nn; i += 7) {
    h = quantizeHash(h, getF64(logA, i), 1.0e6);
  }
  return h;
}

export function benchmark(): u64 {
  arenaReset();
  rngState = 0x4C4F474D_50414445;
  let acc: u64 = 0xcbf29ce484222325;

  // Case 1: 16x16 SPD matrix with large dynamic range
  {
    const n: i32 = 16;
    const a = allocF64(n * n);
    buildSpdMatrix(a, n, 3.2);
    acc = runLogmCase(a, n, 0.20, acc);
    if (acc >= 0xBAD10001 && acc <= 0xBAD10004) return acc;
  }

  // Case 2: 18x18 Non-normal matrix from expm(G) with complex eigenvalues
  {
    const n: i32 = 18;
    const a = allocF64(n * n);
    buildNonNormalExpMatrix(a, n);
    acc = runLogmCase(a, n, 0.18, acc);
  }

  // Case 3: 24x24 Stiff SPD diffusion operator (large spectral radius requiring multiple square roots)
  {
    const n: i32 = 24;
    const a = allocF64(n * n);
    buildDiffusionOperator(a, n);
    acc = runLogmCase(a, n, 0.20, acc);
  }

  // Case 4: 14x14 Tightly-clustered SPD matrix near identity
  {
    const n: i32 = 14;
    const a = allocF64(n * n);
    buildSpdMatrix(a, n, 1.15);
    acc = runLogmCase(a, n, 0.15, acc);
  }

  return acc;
}
