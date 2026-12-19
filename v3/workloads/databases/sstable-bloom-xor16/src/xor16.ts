// Static Xor16 filter constructor (3-wise hypergraph peeling + reverse assignment)
// for 0.0015% (1/65536) false-positive SSTable lookups.

export const MAX_KEYS: i32 = 4096;
export const MAX_CAP: i32 = 6144; // >= 1.23 * MAX_KEYS + 32

export const KEYS_PTR: usize = memory.data(MAX_KEYS * 8);
export const T2COUNT_PTR: usize = memory.data(MAX_CAP);
export const T2HASH_PTR: usize = memory.data(MAX_CAP * 8);
export const ALONE_PTR: usize = memory.data(MAX_CAP * 4);
export const REV_ORDER_PTR: usize = memory.data(MAX_KEYS * 8);
export const REV_H_PTR: usize = memory.data(MAX_KEYS);
export const FINGERPRINTS_PTR: usize = memory.data(MAX_CAP * 2);

// Scratch arrays for 4-way relaxed-SIMD query probing
export const PROBE_EXP_PTR: usize = memory.data(16);
export const PROBE_ACT_PTR: usize = memory.data(16);
export const KEY_VEC_SCRATCH_PTR: usize = memory.data(32);

export var gBlockLen: u32 = 0;
export var gArrayLen: u32 = 0;
export var gSeed: u64 = 0;

@inline
function murmur64(k: u64): u64 {
  let x = k;
  x ^= x >> 33;
  x *= 0xFF51AFD7ED558CCD;
  x ^= x >> 33;
  x *= 0xC4CEB9FE1A85EC53;
  x ^= x >> 33;
  return x;
}

@inline
function mixHash(key: u64, seed: u64): u64 {
  return murmur64(key ^ seed);
}

@inline
function rotl64(x: u64, r: i32): u64 {
  return (x << r) | (x >> (64 - r));
}

@inline
function reduce32(hash: u32, mod: u32): u32 {
  return <u32>((<u64>hash * <u64>mod) >> 32);
}

@inline
function fingerprint16(hash: u64): u16 {
  return <u16>((hash ^ (hash >> 32)) & 0xFFFF);
}

@inline
function getH0(hash: u64, blockLen: u32): u32 {
  return reduce32(<u32>(hash & 0xFFFFFFFF), blockLen);
}

@inline
function getH1(hash: u64, blockLen: u32): u32 {
  return blockLen + reduce32(<u32>(rotl64(hash, 21) & 0xFFFFFFFF), blockLen);
}

@inline
function getH2(hash: u64, blockLen: u32): u32 {
  return (blockLen << 1) + reduce32(<u32>(rotl64(hash, 42) & 0xFFFFFFFF), blockLen);
}

/**
 * Vectorized 16-byte SST key mixer using Wasm 3.0 i8x16.relaxed_swizzle
 * (indices strictly in [0..15]) and i32x4.relaxed_dot_i8x16_i7x16_add_s.
 */
export function simdHashKeyPair(k0: u64, k1: u64): u64 {
  store<u64>(KEY_VEC_SCRATCH_PTR, k0);
  store<u64>(KEY_VEC_SCRATCH_PTR + 8, k1);
  const v = v128.load(KEY_VEC_SCRATCH_PTR);
  const perm = i8x16(6, 13, 2, 9, 15, 4, 11, 0, 8, 3, 14, 5, 1, 12, 7, 10);
  const sw = i8x16.relaxed_swizzle(v, perm);
  const w = i8x16(11, 29, 43, 67, 17, 37, 59, 89, 19, 41, 71, 103, 23, 53, 83, 127);
  const seed = i32x4(0x9E3779B9, 0x85EBCA77, 0xC2B2AE3D, 0x27D4EB2F);
  const dot = i32x4.relaxed_dot_i8x16_i7x16_add_s(sw, w, seed);
  const lo = (<u64><u32>i32x4.extract_lane(dot, 0)) | ((<u64><u32>i32x4.extract_lane(dot, 1)) << 32);
  const hi = (<u64><u32>i32x4.extract_lane(dot, 2)) | ((<u64><u32>i32x4.extract_lane(dot, 3)) << 32);
  return murmur64(lo ^ rotl64(hi, 19));
}

/**
 * Builds a static Xor16 filter over `numKeys` stored in KEYS_PTR via
 * 3-wise hypergraph peeling and reverse fingerprint assignment.
 * Returns the number of seed attempts needed (typically 1).
 */
export function buildXor16(numKeys: i32, initSeed: u64): u32 {
  const cap: u32 = <u32>((123 * numKeys) / 100) + 32;
  const blockLen: u32 = (cap + 2) / 3;
  const arrayLen: u32 = blockLen * 3;
  gBlockLen = blockLen;
  gArrayLen = arrayLen;

  let seed = initSeed;
  let attempts: u32 = 0;

  while (true) {
    attempts++;
    memory.fill(T2COUNT_PTR, 0, <usize>arrayLen);
    memory.fill(T2HASH_PTR, 0, <usize>(arrayLen * 8));

    // Step 1: Map every key to 3 hypergraph vertices (h0, h1, h2)
    for (let i: i32 = 0; i < numKeys; i++) {
      const k = load<u64>(KEYS_PTR + <usize>(i << 3));
      const h = mixHash(k, seed);
      const h0 = getH0(h, blockLen);
      const h1 = getH1(h, blockLen);
      const h2 = getH2(h, blockLen);

      store<u8>(T2COUNT_PTR + <usize>h0, load<u8>(T2COUNT_PTR + <usize>h0) + 1);
      store<u64>(T2HASH_PTR + <usize>(h0 << 3), load<u64>(T2HASH_PTR + <usize>(h0 << 3)) ^ h);

      store<u8>(T2COUNT_PTR + <usize>h1, load<u8>(T2COUNT_PTR + <usize>h1) + 1);
      store<u64>(T2HASH_PTR + <usize>(h1 << 3), load<u64>(T2HASH_PTR + <usize>(h1 << 3)) ^ h);

      store<u8>(T2COUNT_PTR + <usize>h2, load<u8>(T2COUNT_PTR + <usize>h2) + 1);
      store<u64>(T2HASH_PTR + <usize>(h2 << 3), load<u64>(T2HASH_PTR + <usize>(h2 << 3)) ^ h);
    }

    // Step 2: Collect all degree-1 vertices into peeling queue
    let aloneSize: i32 = 0;
    for (let i: u32 = 0; i < arrayLen; i++) {
      if (load<u8>(T2COUNT_PTR + <usize>i) == 1) {
        store<u32>(ALONE_PTR + <usize>(aloneSize << 2), i);
        aloneSize++;
      }
    }

    // Step 3: 3-wise hypergraph peeling loop
    let revSize: i32 = 0;
    while (aloneSize > 0) {
      aloneSize--;
      const v = load<u32>(ALONE_PTR + <usize>(aloneSize << 2));
      if (load<u8>(T2COUNT_PTR + <usize>v) != 1) continue;

      const hash = load<u64>(T2HASH_PTR + <usize>(v << 3));
      const h0 = getH0(hash, blockLen);
      const h1 = getH1(hash, blockLen);
      const h2 = getH2(hash, blockLen);

      let found: u8 = 0;
      if (v == h1) found = 1;
      else if (v == h2) found = 2;

      store<u64>(REV_ORDER_PTR + <usize>(revSize << 3), hash);
      store<u8>(REV_H_PTR + <usize>revSize, found);
      revSize++;

      // Remove edge from all 3 incident vertices
      const c0 = load<u8>(T2COUNT_PTR + <usize>h0) - 1;
      store<u8>(T2COUNT_PTR + <usize>h0, c0);
      store<u64>(T2HASH_PTR + <usize>(h0 << 3), load<u64>(T2HASH_PTR + <usize>(h0 << 3)) ^ hash);
      if (c0 == 1) {
        store<u32>(ALONE_PTR + <usize>(aloneSize << 2), h0);
        aloneSize++;
      }

      const c1 = load<u8>(T2COUNT_PTR + <usize>h1) - 1;
      store<u8>(T2COUNT_PTR + <usize>h1, c1);
      store<u64>(T2HASH_PTR + <usize>(h1 << 3), load<u64>(T2HASH_PTR + <usize>(h1 << 3)) ^ hash);
      if (c1 == 1) {
        store<u32>(ALONE_PTR + <usize>(aloneSize << 2), h1);
        aloneSize++;
      }

      const c2 = load<u8>(T2COUNT_PTR + <usize>h2) - 1;
      store<u8>(T2COUNT_PTR + <usize>h2, c2);
      store<u64>(T2HASH_PTR + <usize>(h2 << 3), load<u64>(T2HASH_PTR + <usize>(h2 << 3)) ^ hash);
      if (c2 == 1) {
        store<u32>(ALONE_PTR + <usize>(aloneSize << 2), h2);
        aloneSize++;
      }
    }

    if (revSize == numKeys) {
      // Peeling succeeded! Proceed to reverse assignment
      gSeed = seed;
      memory.fill(FINGERPRINTS_PTR, 0, <usize>(arrayLen * 2));

      for (let i: i32 = revSize - 1; i >= 0; i--) {
        const hash = load<u64>(REV_ORDER_PTR + <usize>(i << 3));
        const found = load<u8>(REV_H_PTR + <usize>i);
        const h0 = getH0(hash, blockLen);
        const h1 = getH1(hash, blockLen);
        const h2 = getH2(hash, blockLen);

        const fp = fingerprint16(hash);
        const b0 = load<u16>(FINGERPRINTS_PTR + <usize>(h0 << 1));
        const b1 = load<u16>(FINGERPRINTS_PTR + <usize>(h1 << 1));
        const b2 = load<u16>(FINGERPRINTS_PTR + <usize>(h2 << 1));

        if (found == 0) {
          store<u16>(FINGERPRINTS_PTR + <usize>(h0 << 1), fp ^ b1 ^ b2);
        } else if (found == 1) {
          store<u16>(FINGERPRINTS_PTR + <usize>(h1 << 1), fp ^ b0 ^ b2);
        } else {
          store<u16>(FINGERPRINTS_PTR + <usize>(h2 << 1), fp ^ b0 ^ b1);
        }
      }
      return attempts;
    }

    // Rare cycle encountered -> advance seed deterministically and retry
    seed = murmur64(seed + 0x9E3779B97F4A7C15);
    if (attempts > 32) unreachable();
  }
}

/**
 * Vectorized 4-key batch membership check using Wasm 3.0 i32x4.relaxed_laneselect.
 * Returns a 4-bit mask where bit `k` is 1 iff key `k` matches its 16-bit XOR fingerprint.
 */
export function xor16ContainsBatch4(k0: u64, k1: u64, k2: u64, k3: u64): i32 {
  const seed = gSeed;
  const bl = gBlockLen;

  const h0 = mixHash(k0, seed);
  const h1 = mixHash(k1, seed);
  const h2 = mixHash(k2, seed);
  const h3 = mixHash(k3, seed);

  const a0 =
    load<u16>(FINGERPRINTS_PTR + <usize>(getH0(h0, bl) << 1)) ^
    load<u16>(FINGERPRINTS_PTR + <usize>(getH1(h0, bl) << 1)) ^
    load<u16>(FINGERPRINTS_PTR + <usize>(getH2(h0, bl) << 1));
  const a1 =
    load<u16>(FINGERPRINTS_PTR + <usize>(getH0(h1, bl) << 1)) ^
    load<u16>(FINGERPRINTS_PTR + <usize>(getH1(h1, bl) << 1)) ^
    load<u16>(FINGERPRINTS_PTR + <usize>(getH2(h1, bl) << 1));
  const a2 =
    load<u16>(FINGERPRINTS_PTR + <usize>(getH0(h2, bl) << 1)) ^
    load<u16>(FINGERPRINTS_PTR + <usize>(getH1(h2, bl) << 1)) ^
    load<u16>(FINGERPRINTS_PTR + <usize>(getH2(h2, bl) << 1));
  const a3 =
    load<u16>(FINGERPRINTS_PTR + <usize>(getH0(h3, bl) << 1)) ^
    load<u16>(FINGERPRINTS_PTR + <usize>(getH1(h3, bl) << 1)) ^
    load<u16>(FINGERPRINTS_PTR + <usize>(getH2(h3, bl) << 1));

  const vExp = i32x4(
    <i32>fingerprint16(h0),
    <i32>fingerprint16(h1),
    <i32>fingerprint16(h2),
    <i32>fingerprint16(h3)
  );
  const vAct = i32x4(<i32>a0, <i32>a1, <i32>a2, <i32>a3);
  const eq = i32x4.eq(vExp, vAct);
  const hits = i32x4.relaxed_laneselect(i32x4.splat(1), i32x4.splat(0), eq);

  return (
    i32x4.extract_lane(hits, 0) |
    (i32x4.extract_lane(hits, 1) << 1) |
    (i32x4.extract_lane(hits, 2) << 2) |
    (i32x4.extract_lane(hits, 3) << 3)
  );
}
