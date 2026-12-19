// Wasm 3.0 Relaxed-SIMD Kernels for Silo OCC Read-Set Validation & Integrity.

/**
 * Validates 4 observed 64-bit TIDs against 4 current 64-bit TIDs simultaneously
 * using i32x4.relaxed_laneselect with canonical 0 / -1 masks.
 * Returns true iff all 4 (lo, hi) pairs match exactly.
 */
export function simdValidateTidBatch4(
  obsLoPtr: usize,
  obsHiPtr: usize,
  curLoPtr: usize,
  curHiPtr: usize,
  offsetBytes: usize
): bool {
  const vObsLo = v128.load(obsLoPtr + offsetBytes);
  const vCurLo = v128.load(curLoPtr + offsetBytes);
  const vObsHi = v128.load(obsHiPtr + offsetBytes);
  const vCurHi = v128.load(curHiPtr + offsetBytes);

  const zero = i32x4.splat(0);
  const eqLo = i32x4.eq(vObsLo, vCurLo);
  const eqHi = i32x4.eq(vObsHi, vCurHi);

  // Intersect lo & hi equality masks via Wasm 3.0 relaxed_laneselect
  const eqBoth = i32x4.relaxed_laneselect(eqHi, zero, eqLo);
  return i32x4.all_true(eqBoth);
}

/**
 * Computes a deterministic 32-bit integrity digest of a 16-byte record payload
 * using i8x16.relaxed_swizzle (indices strictly in [0..15]) and
 * i32x4.relaxed_dot_i8x16_i7x16_add_s (weights strictly in [0..127]).
 */
export function simdPayloadDigest(payloadPtr: usize): u32 {
  const v = v128.load(payloadPtr);
  const perm = i8x16(5, 11, 2, 14, 7, 1, 13, 9, 0, 15, 4, 10, 12, 6, 3, 8);
  const sw = i8x16.relaxed_swizzle(v, perm);
  const w = i8x16(17, 31, 59, 83, 19, 43, 73, 109, 23, 53, 89, 113, 29, 61, 97, 127);
  const seed = i32x4(0x517CC1B7, 0x27220A95, 0x9E3779B9, 0x85EBCA77);
  const dot = i32x4.relaxed_dot_i8x16_i7x16_add_s(sw, w, seed);

  const a = <u32>i32x4.extract_lane(dot, 0);
  const b = <u32>i32x4.extract_lane(dot, 1);
  const c = <u32>i32x4.extract_lane(dot, 2);
  const d = <u32>i32x4.extract_lane(dot, 3);
  return a ^ (b * 0x9E3779B1) ^ (c * 0x85EBCA77) ^ (d * 0xC2B2AE3D);
}
