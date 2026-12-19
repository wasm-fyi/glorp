// Resettable static bump arena, SplitMix64 PRNG, and FNV-1a 64-bit hasher.

const ARENA_CAPACITY: i32 = 4 * 1024 * 1024;
const ARENA_BASE: usize = memory.data(ARENA_CAPACITY);
let arenaOffset: usize = 0;

export const FNV_OFFSET: u64 = 14695981039346656037;
const FNV_PRIME: u64 = 1099511628211;

@inline
export function arenaReset(): void {
  arenaOffset = 0;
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
export function allocU64(count: i32): usize {
  return allocBytes((<usize>count) << 3, 8);
}

@inline
export function allocU8(count: i32): usize {
  return allocBytes(<usize>count, 4);
}

@inline
export function zeroI32(ptr: usize, count: i32): void {
  for (let i: i32 = 0; i < count; i++) {
    store<i32>(ptr + ((<usize>i) << 2), 0);
  }
}

@inline
export function zeroU64(ptr: usize, count: i32): void {
  for (let i: i32 = 0; i < count; i++) {
    store<u64>(ptr + ((<usize>i) << 3), 0);
  }
}

@inline
export function zeroU8(ptr: usize, count: i32): void {
  for (let i: i32 = 0; i < count; i++) {
    store<u8>(ptr + (<usize>i), 0);
  }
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
export function getU64(ptr: usize, idx: i32): u64 {
  return load<u64>(ptr + ((<usize>idx) << 3));
}

@inline
export function setU64(ptr: usize, idx: i32, val: u64): void {
  store<u64>(ptr + ((<usize>idx) << 3), val);
}

@inline
export function getU8(ptr: usize, idx: i32): u8 {
  return load<u8>(ptr + (<usize>idx));
}

@inline
export function setU8(ptr: usize, idx: i32, val: u8): void {
  store<u8>(ptr + (<usize>idx), val);
}

@inline
export function splitmix64(statePtr: usize): u64 {
  let s = load<u64>(statePtr) + 0x9e3779b97f4a7c15;
  store<u64>(statePtr, s);
  let z = s;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

@inline
export function fnv1aU64(h: u64, v: u64): u64 {
  let x = v;
  let acc = h;
  for (let i: i32 = 0; i < 8; i++) {
    acc ^= x & 0xff;
    acc *= FNV_PRIME;
    x >>= 8;
  }
  return acc;
}
