// Wasm 3.0 Relaxed-SIMD & Bulk-Memory Kernels for RocksDB BlobDB GC.
// All operands to relaxed-SIMD ops are canonical and deterministic so V8 and
// Wasmtime produce identical bit-exact results.

/**
 * Fingerprints a 16-byte key using i8x16.relaxed_swizzle (indices in [0..15])
 * and i32x4.relaxed_dot_i8x16_i7x16_add_s (weights strictly in [0..127]).
 */
export function simdKeyFingerprint(keyPtr: usize): u32 {
  const k = v128.load(keyPtr);
  // Permute bytes deterministically via relaxed_swizzle
  const perm = i8x16(3, 14, 7, 0, 11, 2, 15, 6, 9, 12, 1, 8, 5, 10, 4, 13);
  const shuffled = i8x16.relaxed_swizzle(k, perm);
  // Weights strictly in [0..127] (i7x16 domain)
  const weights = i8x16(13, 29, 47, 71, 19, 53, 89, 107, 17, 41, 79, 113, 23, 61, 97, 127);
  const seed = i32x4(0x13579BDF, 0x2468ACE0, 0x55AA33CC, 0x77119933);
  const dot = i32x4.relaxed_dot_i8x16_i7x16_add_s(shuffled, weights, seed);

  const l0 = <u32>i32x4.extract_lane(dot, 0);
  const l1 = <u32>i32x4.extract_lane(dot, 1);
  const l2 = <u32>i32x4.extract_lane(dot, 2);
  const l3 = <u32>i32x4.extract_lane(dot, 3);
  let h = l0 ^ (l1 * 0x9E3779B1) ^ (l2 * 0x85EBCA77) ^ (l3 * 0xC2B2AE3D);
  h ^= h >> 16;
  h *= 0x7FEB352D;
  h ^= h >> 15;
  return h;
}

/**
 * Vectorized blob payload checksum over 16-byte blocks using
 * i8x16.relaxed_swizzle + i32x4.relaxed_dot_i8x16_i7x16_add_s.
 */
export function simdBlobChecksum(ptr: usize, len: i32): u32 {
  let acc = i32x4.splat(0x20261218);
  const perm = i8x16(1, 5, 9, 13, 2, 6, 10, 14, 3, 7, 11, 15, 0, 4, 8, 12);
  const weights = i8x16(7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53, 59, 61, 67);

  let off: i32 = 0;
  while (off + 16 <= len) {
    const chunk = v128.load(ptr + <usize>off);
    const sw = i8x16.relaxed_swizzle(chunk, perm);
    acc = i32x4.relaxed_dot_i8x16_i7x16_add_s(sw, weights, acc);
    off += 16;
  }

  let h: u32 =
    <u32>i32x4.extract_lane(acc, 0) ^
    (<u32>i32x4.extract_lane(acc, 1) * 0x9E3779B1) ^
    (<u32>i32x4.extract_lane(acc, 2) * 0x85EBCA77) ^
    (<u32>i32x4.extract_lane(acc, 3) * 0xC2B2AE3D);

  while (off < len) {
    h = (h ^ <u32>load<u8>(ptr + <usize>off)) * 16777619;
    off++;
  }
  return h ^ (h >> 16);
}

/**
 * Evaluates 4 blob files simultaneously for GC eligibility using
 * Wasm 3.0 i32x4.relaxed_laneselect with canonical 0 / -1 masks.
 *
 * Returns a 4-bit mask (bits 0..3) indicating which of the 4 blob files
 * are sealed, non-reclaimed, have totalBytes > 0, and satisfy:
 *   liveBytes * 1000 < totalBytes * cutoffPermille
 */
export function simdEvalBlobGcBatch4(
  sealedPtr: usize,
  reclaimedPtr: usize,
  totalPtr: usize,
  livePtr: usize,
  baseIdx: i32,
  cutoffPermille: i32
): i32 {
  const byteOff: usize = <usize>(baseIdx << 2);
  const vSealed = v128.load(sealedPtr + byteOff);
  const vRecl = v128.load(reclaimedPtr + byteOff);
  const vTotal = v128.load(totalPtr + byteOff);
  const vLive = v128.load(livePtr + byteOff);

  const zero = i32x4.splat(0);
  const one = i32x4.splat(1);
  const allOnes = i32x4.splat(-1);

  const mSealed = i32x4.eq(vSealed, one);
  const mNotRecl = i32x4.eq(vRecl, zero);
  const mNonZero = i32x4.gt_s(vTotal, zero);

  const vCutoff = i32x4.splat(cutoffPermille);
  const vThousand = i32x4.splat(1000);
  const lhs = i32x4.mul(vLive, vThousand);
  const rhs = i32x4.mul(vTotal, vCutoff);
  const mFrag = i32x4.lt_s(lhs, rhs);

  // Chain canonical mask intersections using Wasm 3.0 relaxed_laneselect
  const m1 = i32x4.relaxed_laneselect(mNotRecl, zero, mSealed);
  const m2 = i32x4.relaxed_laneselect(mNonZero, zero, m1);
  const mAll = i32x4.relaxed_laneselect(mFrag, zero, m2);
  const bits = i32x4.relaxed_laneselect(allOnes, zero, mAll);

  let mask: i32 = 0;
  if (i32x4.extract_lane(bits, 0) != 0) mask |= 1;
  if (i32x4.extract_lane(bits, 1) != 0) mask |= 2;
  if (i32x4.extract_lane(bits, 2) != 0) mask |= 4;
  if (i32x4.extract_lane(bits, 3) != 0) mask |= 8;
  return mask;
}

/**
 * Compares two 16-byte keys lexicographically (returns -1, 0, or +1).
 */
export function compareKey16(aPtr: usize, bPtr: usize): i32 {
  const va = v128.load(aPtr);
  const vb = v128.load(bPtr);
  const eqMask = i8x16.bitmask(i8x16.eq(va, vb));
  if (eqMask == 0xFFFF) return 0;

  // Find first differing byte
  const diff = ctz<i32>(eqMask ^ 0xFFFF);
  const ba = load<u8>(aPtr + <usize>diff);
  const bb = load<u8>(bPtr + <usize>diff);
  return ba < bb ? -1 : 1;
}

export function copyKey16(dstPtr: usize, srcPtr: usize): void {
  v128.store(dstPtr, v128.load(srcPtr));
}

export function makeDeterministicKey16(dstPtr: usize, keyId: u32, shard: u32): void {
  const p0 = <u64>shard * 0x9E3779B97F4A7C15 + <u64>keyId;
  const p1 = (<u64>keyId ^ 0xA5A55A5A) * 0xBF58476D1CE4E5B9;
  store<u64>(dstPtr, bswap<u64>(p0));
  store<u64>(dstPtr + 8, bswap<u64>(p1));
}
