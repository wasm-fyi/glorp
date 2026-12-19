import "./abort";
import { trsmBlockedLower, trsmBlockedUpper } from "./trsm";

const MAX_M: i32 = 96;
const MAX_N: i32 = 64;

// Static 16-byte aligned column-major buffers (zero allocations, 100% idempotent)
const L_MAT: usize = memory.data(MAX_M * MAX_M * 8, 16);
const U_MAT: usize = memory.data(MAX_M * MAX_M * 8, 16);
const B_ORIG: usize = memory.data(MAX_M * MAX_N * 8, 16);
const X_WORK: usize = memory.data(MAX_M * MAX_N * 8, 16);

@inline
function idx(base: usize, r: i32, c: i32, ld: i32): f64 {
  return load<f64>(base + ((<usize>(c * ld + r)) << 3));
}

@inline
function setIdx(base: usize, r: i32, c: i32, ld: i32, v: f64): void {
  store<f64>(base + ((<usize>(c * ld + r)) << 3), v);
}

@inline
function fnv1a64(h: u64, v: u64): u64 {
  h ^= v;
  return h * 1099511628211;
}

@inline
function roundI64(x: f64): i64 {
  return x >= 0.0 ? <i64>(x + 0.5) : <i64>(x - 0.5);
}

function initLowerUpperAndRhs(m: i32, n: i32, seed: u64): void {
  let s = seed;
  for (let c: i32 = 0; c < m; c++) {
    for (let r: i32 = 0; r < m; r++) {
      s += 0x9e3779b97f4a7c15;
      let z = s;
      z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
      z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
      z ^= (z >> 31);
      const u = <f64>(z >> 11) * (1.0 / <f64>(<u64>1 << 53));

      if (r == c) {
        const d = 2.4 + 0.6 * u;
        setIdx(L_MAT, r, c, m, d);
        setIdx(U_MAT, r, c, m, d);
      } else if (r > c) {
        const lv = ((u - 0.5) * 0.45) / (1.0 + 0.15 * <f64>(r - c));
        setIdx(L_MAT, r, c, m, lv);
        setIdx(U_MAT, r, c, m, 0.0);
      } else {
        const uv = ((u - 0.5) * 0.45) / (1.0 + 0.15 * <f64>(c - r));
        setIdx(L_MAT, r, c, m, 0.0);
        setIdx(U_MAT, r, c, m, uv);
      }
    }
  }

  for (let c: i32 = 0; c < n; c++) {
    for (let r: i32 = 0; r < m; r++) {
      const val = Math.sin(<f64>(r + 1) * 0.17 + <f64>c * 0.23) + 0.35 * Math.cos(<f64>(r * 2 - c) * 0.11);
      setIdx(B_ORIG, r, c, m, val);
      setIdx(X_WORK, r, c, m, val);
    }
  }
}

function measureLowerResidual(m: i32, n: i32, alpha: f64): f64 {
  let errSq: f64 = 0.0;
  for (let c: i32 = 0; c < n; c++) {
    for (let r: i32 = 0; r < m; r++) {
      let lx: f64 = 0.0;
      for (let k: i32 = 0; k <= r; k++) {
        lx += idx(L_MAT, r, k, m) * idx(X_WORK, k, c, m);
      }
      const d = lx - alpha * idx(B_ORIG, r, c, m);
      errSq += d * d;
    }
  }
  return Math.sqrt(errSq);
}

function measureUpperResidual(m: i32, n: i32, alpha: f64): f64 {
  let errSq: f64 = 0.0;
  for (let c: i32 = 0; c < n; c++) {
    for (let r: i32 = 0; r < m; r++) {
      let ux: f64 = 0.0;
      for (let k: i32 = r; k < m; k++) {
        ux += idx(U_MAT, r, k, m) * idx(X_WORK, k, c, m);
      }
      const d = ux - alpha * idx(B_ORIG, r, c, m);
      errSq += d * d;
    }
  }
  return Math.sqrt(errSq);
}

function runTrsmCase(h: u64, m: i32, n: i32, alpha: f64, nb: i32, seed: u64): u64 {
  initLowerUpperAndRhs(m, n, seed);

  // 1. Blocked lower TRSM: L * X = alpha * B
  trsmBlockedLower(m, n, alpha, L_MAT, m, X_WORK, m, nb);
  const resL = measureLowerResidual(m, n, alpha);
  h = fnv1a64(h, <u64>roundI64(resL * 1e12));

  for (let c: i32 = 0; c < n; c++) {
    for (let r: i32 = 0; r < m; r++) {
      const v = idx(X_WORK, r, c, m);
      h = fnv1a64(h, <u64>roundI64(v * 1e9));
      setIdx(B_ORIG, r, c, m, v);
    }
  }

  // 2. Blocked upper TRSM: U * Y = 1.0 * X
  trsmBlockedUpper(m, n, 1.0, U_MAT, m, X_WORK, m, nb);
  const resU = measureUpperResidual(m, n, 1.0);
  h = fnv1a64(h, <u64>roundI64(resU * 1e12));

  for (let c: i32 = 0; c < n; c++) {
    for (let r: i32 = 0; r < m; r++) {
      h = fnv1a64(h, <u64>roundI64(idx(X_WORK, r, c, m) * 1e9));
    }
  }
  return h;
}

export function benchmark(): u64 {
  let h: u64 = 14695981039346656037;
  h = runTrsmCase(h, 96, 48, 1.25, 16, 0x7253_0001_CAFEBABE);
  h = runTrsmCase(h, 80, 64, 0.85, 12, 0x7253_0002_DEADBEEF);
  return h;
}
