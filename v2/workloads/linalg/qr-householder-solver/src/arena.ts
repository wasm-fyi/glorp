// Static arena allocator, PRNG, hashing, and f64x2 SIMD column-major vector ops.

const ARENA_BYTES: i32 = 2 * 1024 * 1024;
const ARENA_BASE: usize = memory.data(ARENA_BYTES);
let arenaOffset: usize = 0;

export const FNV_OFFSET: u64 = 14695981039346656037;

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

export function arenaAllocF64(count: i32): usize {
  const aligned: usize = (arenaOffset + 15) & ~(<usize>15);
  const bytes: usize = (<usize>count) << 3;
  const ptr = ARENA_BASE + aligned;
  arenaOffset = aligned + bytes;
  if (arenaOffset > <usize>ARENA_BYTES) unreachable();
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
export function mix64(h: u64, v: u64): u64 {
  let x: u64 = (h ^ v) * 0x9E3779B97F4A7C15;
  x = (x ^ (x >> 30)) * 0xBF58476D1CE4E5B9;
  return x ^ (x >> 31);
}

@inline
export function quantHash(h: u64, val: f64, scale: f64): u64 {
  const clean: f64 = val == 0.0 ? 0.0 : val;
  let scaled = clean * scale;
  if (scaled > 9.0e15) scaled = 9.0e15;
  if (scaled < -9.0e15) scaled = -9.0e15;
  const q: i64 = <i64>Math.round(scaled);
  return mix64(h, <u64>q);
}

// SIMD128 f64x2 dot product of a[0..n-1] and b[0..n-1]
export function simdDot(a: usize, b: usize, n: i32): f64 {
  let acc = f64x2.splat(0.0);
  let i: i32 = 0;
  const n2 = n & ~1;
  for (; i < n2; i += 2) {
    const off = (<usize>i) << 3;
    const va = v128.load(a + off);
    const vb = v128.load(b + off);
    acc = f64x2.add(acc, f64x2.mul(va, vb));
  }
  let sum = f64x2.extract_lane(acc, 0) + f64x2.extract_lane(acc, 1);
  if (i < n) {
    sum += load<f64>(a + ((<usize>i) << 3)) * load<f64>(b + ((<usize>i) << 3));
  }
  return sum;
}

// SIMD128 f64x2 y[0..n-1] += alpha * x[0..n-1]
export function simdAxpy(y: usize, alpha: f64, x: usize, n: i32): void {
  const va = f64x2.splat(alpha);
  let i: i32 = 0;
  const n2 = n & ~1;
  for (; i < n2; i += 2) {
    const off = (<usize>i) << 3;
    const vy = v128.load(y + off);
    const vx = v128.load(x + off);
    v128.store(y + off, f64x2.add(vy, f64x2.mul(va, vx)));
  }
  if (i < n) {
    const off = (<usize>i) << 3;
    store<f64>(y + off, load<f64>(y + off) + alpha * load<f64>(x + off));
  }
}

export function simdScale(x: usize, alpha: f64, n: i32): void {
  const va = f64x2.splat(alpha);
  let i: i32 = 0;
  const n2 = n & ~1;
  for (; i < n2; i += 2) {
    const off = (<usize>i) << 3;
    v128.store(x + off, f64x2.mul(v128.load(x + off), va));
  }
  if (i < n) {
    const off = (<usize>i) << 3;
    store<f64>(x + off, load<f64>(x + off) * alpha);
  }
}

export function vecNorm2(x: usize, n: i32): f64 {
  return Math.sqrt(simdDot(x, x, n));
}
