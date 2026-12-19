// Static resettable bump arena + deterministic PRNG + FNV-1a 64-bit hasher.
// Zero dynamic runtime allocations -> 100% pure, idempotent, zero-import MVP Wasm.

const ARENA_CAPACITY: i32 = 2 * 1024 * 1024; // 2 MiB static linear memory slab
const ARENA_BASE: usize = memory.data(ARENA_CAPACITY);
let arenaOffset: usize = 0;

@inline
export function arenaReset(): void {
  arenaOffset = 0;
}

@inline
export function arenaMark(): usize {
  return arenaOffset;
}

@inline
export function arenaRestore(mark: usize): void {
  arenaOffset = mark;
}

@inline
export function allocBytes(bytes: usize, align: usize = 8): usize {
  const mask = align - 1;
  const aligned = (arenaOffset + mask) & ~mask;
  const ptr = ARENA_BASE + aligned;
  arenaOffset = aligned + bytes;
  return ptr;
}

@inline
export function allocI32(count: i32): usize {
  return allocBytes((<usize>count) << 2, 4);
}

@inline
export function allocI64(count: i32): usize {
  return allocBytes((<usize>count) << 3, 8);
}

@inline
export function allocF64(count: i32): usize {
  return allocBytes((<usize>count) << 3, 8);
}

@inline
export function allocU8(count: i32): usize {
  return allocBytes(<usize>count, 4);
}

@inline
export function getI32(ptr: usize, idx: i32): i32 {
  return load<i32>(ptr + ((<usize>idx) << 2));
}

@inline
export function setI32(ptr: usize, idx: i32, val: i32): void {
  store<i32>(ptr + ((<usize>idx) << 2), val);
}

@inline
export function getI64(ptr: usize, idx: i32): i64 {
  return load<i64>(ptr + ((<usize>idx) << 3));
}

@inline
export function setI64(ptr: usize, idx: i32, val: i64): void {
  store<i64>(ptr + ((<usize>idx) << 3), val);
}

@inline
export function getF64(ptr: usize, idx: i32): f64 {
  return load<f64>(ptr + ((<usize>idx) << 3));
}

@inline
export function setF64(ptr: usize, idx: i32, val: f64): void {
  store<f64>(ptr + ((<usize>idx) << 3), val);
}

@inline
export function getU8(ptr: usize, idx: i32): u8 {
  return load<u8>(ptr + <usize>idx);
}

@inline
export function setU8(ptr: usize, idx: i32, val: u8): void {
  store<u8>(ptr + <usize>idx, val);
}

export function fillI32(ptr: usize, count: i32, val: i32): void {
  for (let i = 0; i < count; i++) {
    setI32(ptr, i, val);
  }
}

export function fillI64(ptr: usize, count: i32, val: i64): void {
  for (let i = 0; i < count; i++) {
    setI64(ptr, i, val);
  }
}

export function fillF64(ptr: usize, count: i32, val: f64): void {
  for (let i = 0; i < count; i++) {
    setF64(ptr, i, val);
  }
}

export function fillU8(ptr: usize, count: i32, val: u8): void {
  for (let i = 0; i < count; i++) {
    setU8(ptr, i, val);
  }
}

// Deterministic SplitMix64 PRNG stored as module scalar state.
let rngState: u64 = 0x9E3779B97F4A7C15;

@inline
export function rngSeed(seed: u64): void {
  rngState = seed;
}

@inline
export function rngNextU64(): u64 {
  rngState += 0x9E3779B97F4A7C15;
  let z = rngState;
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
  return z ^ (z >> 31);
}

@inline
export function rngRange(bound: i32): i32 {
  return <i32>(rngNextU64() % <u64>bound);
}

// FNV-1a 64-bit checksum utilities.
export const FNV_OFFSET: u64 = 14695981039346656037;
const FNV_PRIME: u64 = 1099511628211;

@inline
export function mixU64(h: u64, v: u64): u64 {
  h ^= v;
  h *= FNV_PRIME;
  return h;
}

@inline
export function mixI32(h: u64, v: i32): u64 {
  return mixU64(h, <u64>(<u32>v));
}

@inline
export function mixI64(h: u64, v: i64): u64 {
  return mixU64(h, <u64>v);
}

@inline
export function mixF64(h: u64, v: f64): u64 {
  return mixU64(h, reinterpret<u64>(v));
}
