// 512-vertex SIMD128 bitset (64 bytes = 4 x v128 lanes = 8 x u64 words)
export const MAX_V: i32 = 512;
export const BS_BYTES: usize = 64;
export const BS_WORDS: i32 = 8;

@inline
export function bsZero(dst: usize): void {
  const z = i64x2.splat(0);
  v128.store(dst, z);
  v128.store(dst + 16, z);
  v128.store(dst + 32, z);
  v128.store(dst + 48, z);
}

@inline
export function bsCopy(dst: usize, src: usize): void {
  v128.store(dst, v128.load(src));
  v128.store(dst + 16, v128.load(src + 16));
  v128.store(dst + 32, v128.load(src + 32));
  v128.store(dst + 48, v128.load(src + 48));
}

@inline
export function bsOr(dst: usize, a: usize, b: usize): void {
  v128.store(dst, v128.or(v128.load(a), v128.load(b)));
  v128.store(dst + 16, v128.or(v128.load(a + 16), v128.load(b + 16)));
  v128.store(dst + 32, v128.or(v128.load(a + 32), v128.load(b + 32)));
  v128.store(dst + 48, v128.or(v128.load(a + 48), v128.load(b + 48)));
}

@inline
export function bsAnd(dst: usize, a: usize, b: usize): void {
  v128.store(dst, v128.and(v128.load(a), v128.load(b)));
  v128.store(dst + 16, v128.and(v128.load(a + 16), v128.load(b + 16)));
  v128.store(dst + 32, v128.and(v128.load(a + 32), v128.load(b + 32)));
  v128.store(dst + 48, v128.and(v128.load(a + 48), v128.load(b + 48)));
}

// dst = a & ~b
@inline
export function bsAndNot(dst: usize, a: usize, b: usize): void {
  v128.store(dst, v128.andnot(v128.load(a), v128.load(b)));
  v128.store(dst + 16, v128.andnot(v128.load(a + 16), v128.load(b + 16)));
  v128.store(dst + 32, v128.andnot(v128.load(a + 32), v128.load(b + 32)));
  v128.store(dst + 48, v128.andnot(v128.load(a + 48), v128.load(b + 48)));
}

@inline
export function bsAny(a: usize): bool {
  const c0 = v128.or(v128.load(a), v128.load(a + 16));
  const c1 = v128.or(v128.load(a + 32), v128.load(a + 48));
  return v128.any_true(v128.or(c0, c1));
}

@inline
export function bsIntersects(a: usize, b: usize): bool {
  const c0 = v128.and(v128.load(a), v128.load(b));
  const c1 = v128.and(v128.load(a + 16), v128.load(b + 16));
  const c2 = v128.and(v128.load(a + 32), v128.load(b + 32));
  const c3 = v128.and(v128.load(a + 48), v128.load(b + 48));
  return v128.any_true(v128.or(v128.or(c0, c1), v128.or(c2, c3)));
}

@inline
export function bsTest(a: usize, idx: i32): bool {
  const w = load<u64>(a + (<usize>(idx >> 6) << 3));
  return ((w >> <u64>(idx & 63)) & 1) != 0;
}

@inline
export function bsSet(a: usize, idx: i32): void {
  const off = a + (<usize>(idx >> 6) << 3);
  store<u64>(off, load<u64>(off) | (1 << <u64>(idx & 63)));
}

@inline
export function bsClear(a: usize, idx: i32): void {
  const off = a + (<usize>(idx >> 6) << 3);
  store<u64>(off, load<u64>(off) & ~(1 << <u64>(idx & 63)));
}

export function bsPopcount(a: usize): i32 {
  let cnt: i32 = 0;
  for (let i: i32 = 0; i < BS_WORDS; i++) {
    cnt += <i32>popcnt<u64>(load<u64>(a + (<usize>i << 3)));
  }
  return cnt;
}

export function bsHash(a: usize, seed: u64): u64 {
  let h: u64 = seed;
  for (let i: i32 = 0; i < BS_WORDS; i++) {
    const w = load<u64>(a + (<usize>i << 3));
    h ^= w + 0x9e3779b97f4a7c15 + (h << 6) + (h >> 2);
  }
  return h;
}
