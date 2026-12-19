// Deterministic static memory arena, PRNG, hashing, and f64x2 SIMD BLAS kernels.

const ARENA_BYTES: i32 = 3 * 1024 * 1024; // 3 MiB static workspace
const ARENA_BASE: usize = memory.data(ARENA_BYTES);
let arenaOffset: usize = 0;

export function arenaReset(): void {
  arenaOffset = 0;
}

@inline
export function arenaSave(): usize {
  return arenaOffset;
}

@inline
export function arenaRestore(mark: usize): void {
  arenaOffset = mark;
}

export function arenaAllocBytes(bytes: usize): usize {
  const aligned: usize = (arenaOffset + 15) & ~(<usize>15);
  const ptr = ARENA_BASE + aligned;
  arenaOffset = aligned + bytes;
  if (arenaOffset > <usize>ARENA_BYTES) unreachable();
  return ptr;
}

export function arenaAllocF64(count: i32): usize {
  const bytes: usize = (<usize>count) << 3;
  const ptr = arenaAllocBytes(bytes);
  memory.fill(ptr, 0, bytes);
  return ptr;
}

export function arenaAllocI32(count: i32): usize {
  const bytes: usize = (<usize>count) << 2;
  const ptr = arenaAllocBytes(bytes);
  memory.fill(ptr, 0, bytes);
  return ptr;
}

export function arenaAllocI8(count: i32): usize {
  const bytes: usize = <usize>count;
  const ptr = arenaAllocBytes(bytes);
  memory.fill(ptr, 0, bytes);
  return ptr;
}

@inline
export function getF64(base: usize, idx: i32): f64 {
  return load<f64>(base + ((<usize>idx) << 3));
}

@inline
export function setF64(base: usize, idx: i32, v: f64): void {
  store<f64>(base + ((<usize>idx) << 3), v);
}

@inline
export function getI32(base: usize, idx: i32): i32 {
  return load<i32>(base + ((<usize>idx) << 2));
}

@inline
export function setI32(base: usize, idx: i32, v: i32): void {
  store<i32>(base + ((<usize>idx) << 2), v);
}

@inline
export function getI8(base: usize, idx: i32): i32 {
  // Explicit i8 sign-extension load
  return <i32>load<i8>(base + <usize>idx);
}

@inline
export function setI8(base: usize, idx: i32, v: i32): void {
  store<i8>(base + <usize>idx, <i8>v);
}

// Deterministic SplitMix64 PRNG
let rngState: u64 = 0x123456789abcdef0;

export function rngSeed(s: u64): void {
  rngState = s;
}

export function rngNextU64(): u64 {
  rngState += 0x9e3779b97f4a7c15;
  let z = rngState;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

// Uniform in [-1, 1]
export function rngUniform(): f64 {
  const u = rngNextU64() >> 11;
  return (<f64>u) * (2.0 / 9007199254740992.0) - 1.0;
}

// Approximate standard normal via Irwin-Hall (sum of 6 uniforms, zero transcendentals)
export function rngNormal(): f64 {
  let s: f64 = 0.0;
  for (let i = 0; i < 6; i++) {
    s += rngUniform();
  }
  return s * 0.7071067811865476; // / sqrt(2) -> variance = 1.0
}

// Deterministic FNV-1a 64-bit mixing
export const FNV_OFFSET: u64 = 14695981039346656037;
const FNV_PRIME: u64 = 1099511628211;

@inline
export function hashU64(h: u64, v: u64): u64 {
  h ^= v;
  return h * FNV_PRIME;
}

// Quantize finite f64 into a signed 64-bit integer using saturating float-to-int
export function hashF64(h: u64, v: f64): u64 {
  if (isNaN(v)) return hashU64(h, 0xdeadbeefcafebabe);
  const clamped = Math.max(-1e9, Math.min(1e9, v));
  const scaled = clamped * 1e6;
  const q: i64 = <i64>Math.trunc(scaled);
  return hashU64(h, <u64>q);
}

// --- f64x2 SIMD Vector & Matrix Kernels ---

export function vecDot(a: usize, b: usize, n: i32): f64 {
  let acc = f64x2.splat(0.0);
  let i: i32 = 0;
  const limit = n & ~1;
  for (; i < limit; i += 2) {
    const off = (<usize>i) << 3;
    const va = v128.load(a + off);
    const vb = v128.load(b + off);
    acc = f64x2.add(acc, f64x2.mul(va, vb));
  }
  let sum = f64x2.extract_lane(acc, 0) + f64x2.extract_lane(acc, 1);
  if (i < n) {
    sum += getF64(a, i) * getF64(b, i);
  }
  return sum;
}

export function vecNorm2(a: usize, n: i32): f64 {
  return Math.sqrt(vecDot(a, a, n));
}

// y[0..n] += alpha * x[0..n]
export function vecAxpy(y: usize, x: usize, alpha: f64, n: i32): void {
  const va = f64x2.splat(alpha);
  let i: i32 = 0;
  const limit = n & ~1;
  for (; i < limit; i += 2) {
    const off = (<usize>i) << 3;
    const vx = v128.load(x + off);
    const vy = v128.load(y + off);
    v128.store(y + off, f64x2.add(vy, f64x2.mul(va, vx)));
  }
  if (i < n) {
    setF64(y, i, getF64(y, i) + alpha * getF64(x, i));
  }
}

export function vecScale(x: usize, alpha: f64, n: i32): void {
  const va = f64x2.splat(alpha);
  let i: i32 = 0;
  const limit = n & ~1;
  for (; i < limit; i += 2) {
    const off = (<usize>i) << 3;
    v128.store(x + off, f64x2.mul(v128.load(x + off), va));
  }
  if (i < n) {
    setF64(x, i, getF64(x, i) * alpha);
  }
}

export function vecCopy(dst: usize, src: usize, n: i32): void {
  memory.copy(dst, src, (<usize>n) << 3);
}

export function vecZero(dst: usize, n: i32): void {
  memory.fill(dst, 0, (<usize>n) << 3);
}

// C (m x n) = A (m x k) * B (k x n), row-major, f64x2 SIMD inner j-loop
export function matMul(c: usize, a: usize, b: usize, m: i32, k: i32, n: i32): void {
  vecZero(c, m * n);
  const n2 = n & ~1;
  for (let i: i32 = 0; i < m; i++) {
    const cRow = c + ((<usize>(i * n)) << 3);
    const aRow = a + ((<usize>(i * k)) << 3);
    for (let p: i32 = 0; p < k; p++) {
      const aip = load<f64>(aRow + ((<usize>p) << 3));
      if (aip == 0.0) continue;
      const va = f64x2.splat(aip);
      const bRow = b + ((<usize>(p * n)) << 3);
      let j: i32 = 0;
      for (; j < n2; j += 2) {
        const off = (<usize>j) << 3;
        const vc = v128.load(cRow + off);
        const vb = v128.load(bRow + off);
        v128.store(cRow + off, f64x2.add(vc, f64x2.mul(va, vb)));
      }
      if (j < n) {
        const off = (<usize>j) << 3;
        store<f64>(cRow + off, load<f64>(cRow + off) + aip * load<f64>(bRow + off));
      }
    }
  }
}

// C (m x n) = A^T (m x k) * B (k x n), where A is (k x m)
export function matMulTransA(c: usize, a: usize, b: usize, m: i32, k: i32, n: i32): void {
  vecZero(c, m * n);
  const n2 = n & ~1;
  for (let p: i32 = 0; p < k; p++) {
    const aRow = a + ((<usize>(p * m)) << 3);
    const bRow = b + ((<usize>(p * n)) << 3);
    for (let i: i32 = 0; i < m; i++) {
      const api = load<f64>(aRow + ((<usize>i) << 3));
      if (api == 0.0) continue;
      const va = f64x2.splat(api);
      const cRow = c + ((<usize>(i * n)) << 3);
      let j: i32 = 0;
      for (; j < n2; j += 2) {
        const off = (<usize>j) << 3;
        const vc = v128.load(cRow + off);
        const vb = v128.load(bRow + off);
        v128.store(cRow + off, f64x2.add(vc, f64x2.mul(va, vb)));
      }
      if (j < n) {
        const off = (<usize>j) << 3;
        store<f64>(cRow + off, load<f64>(cRow + off) + api * load<f64>(bRow + off));
      }
    }
  }
}

// C (m x n) = A (m x k) * B^T (k x n), where B is (n x k)
export function matMulTransB(c: usize, a: usize, b: usize, m: i32, k: i32, n: i32): void {
  for (let i: i32 = 0; i < m; i++) {
    const aRow = a + ((<usize>(i * k)) << 3);
    const cRow = c + ((<usize>(i * n)) << 3);
    for (let j: i32 = 0; j < n; j++) {
      const bRow = b + ((<usize>(j * k)) << 3);
      store<f64>(cRow + ((<usize>j) << 3), vecDot(aRow, bRow, k));
    }
  }
}

// y (m) = A (m x n) * x (n)
export function matVec(y: usize, a: usize, x: usize, m: i32, n: i32): void {
  for (let i: i32 = 0; i < m; i++) {
    const aRow = a + ((<usize>(i * n)) << 3);
    setF64(y, i, vecDot(aRow, x, n));
  }
}

export function matIdentity(a: usize, n: i32): void {
  vecZero(a, n * n);
  for (let i: i32 = 0; i < n; i++) {
    setF64(a, i * n + i, 1.0);
  }
}
