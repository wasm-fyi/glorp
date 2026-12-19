// Wasm 3.0 SIMD128 & Relaxed-SIMD limb vector utilities for 256-bit MPFR significands.
// All relaxed-SIMD operands use canonical indices/masks so V8 and Wasmtime agree bit-for-bit.

@external("mpfr_hints", "mpfr_find_msb_limb")
export declare function mpfrFindMsbLimb(ptr: usize, n: i32): i32;

@external("mpfr_hints", "mpfr_cordic_rotate_tail")
export declare function mpfrCordicRotateTail(
  statePtr: usize,
  atanTbl: usize,
  tmpPtr: usize,
  iters: i32
): i32;

/**
 * Computes a deterministic 64-bit fingerprint over an 8-limb (32-byte) 256-bit
 * significand plus slot metadata using Wasm 3.0 relaxed_swizzle + relaxed_dot + relaxed_laneselect.
 */
export function simdSlotChecksum(slotPtr: usize): u64 {
  const meta = v128.load(slotPtr);
  const lo = v128.load(slotPtr + 16);
  const hi = v128.load(slotPtr + 32);

  const perm1 = i8x16(3, 14, 7, 0, 11, 2, 15, 6, 9, 12, 1, 8, 5, 10, 4, 13);
  const perm2 = i8x16(5, 0, 13, 8, 2, 11, 4, 15, 1, 6, 14, 9, 3, 12, 7, 10);
  const weights = i8x16(13, 29, 47, 71, 19, 53, 89, 107, 17, 41, 79, 113, 23, 61, 97, 127);

  const swMeta = i8x16.relaxed_swizzle(meta, perm1);
  const swLo = i8x16.relaxed_swizzle(lo, perm2);
  const swHi = i8x16.relaxed_swizzle(hi, perm1);

  let acc = i32x4(0x13579BDF, 0x2468ACE0, 0x55AA33CC, 0x77119933);
  acc = i32x4.relaxed_dot_i8x16_i7x16_add_s(swMeta, weights, acc);
  acc = i32x4.relaxed_dot_i8x16_i7x16_add_s(swLo, weights, acc);
  acc = i32x4.relaxed_dot_i8x16_i7x16_add_s(swHi, weights, acc);

  const mask = i32x4.ne(lo, hi);
  const sel = i32x4.relaxed_laneselect(acc, v128.xor(acc, hi), mask);

  const a0 = <u64>(<u32>i32x4.extract_lane(sel, 0));
  const a1 = <u64>(<u32>i32x4.extract_lane(sel, 1));
  const a2 = <u64>(<u32>i32x4.extract_lane(sel, 2));
  const a3 = <u64>(<u32>i32x4.extract_lane(sel, 3));

  let h: u64 = (a0 | (a1 << 32)) ^ ((a2 | (a3 << 32)) * 0x9E3779B97F4A7C15);
  h ^= h >> 30;
  h *= 0xBF58476D1CE4E5B9;
  h ^= h >> 27;
  h *= 0x94D049BB133111EB;
  return h ^ (h >> 31);
}

/**
 * Checks if a 256-bit significand (8 limbs at ptr) is all zeros using SIMD128.
 */
export function simdLimbsIsZero(limbsPtr: usize): bool {
  const v0 = v128.load(limbsPtr);
  const v1 = v128.load(limbsPtr + 16);
  const orV = v128.or(v0, v1);
  return !v128.any_true(orV);
}
