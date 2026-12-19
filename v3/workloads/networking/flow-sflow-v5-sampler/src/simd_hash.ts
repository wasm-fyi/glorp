// Wasm 3.0 Relaxed-SIMD 5-tuple hashing and heavy-hitter selection kernels.
// All operands are canonical/bounded so V8 and Wasmtime produce identical results.

export function simdComputeSketchHashes(tuplePtr: usize, outRowHashesPtr: usize): u64 {
  const k0 = v128.load(tuplePtr);
  const k1 = v128.load(tuplePtr + 16);

  // Permute bytes deterministically (indices strictly in [0..15])
  const perm0 = i8x16(3, 14, 7, 0, 11, 2, 15, 6, 9, 12, 1, 8, 5, 10, 4, 13);
  const perm1 = i8x16(12, 5, 0, 9, 15, 4, 10, 1, 7, 14, 3, 11, 2, 8, 6, 13);
  const s0 = i8x16.relaxed_swizzle(k0, perm0);
  const s1 = i8x16.relaxed_swizzle(k1, perm1);

  // Weights strictly in [0..127] (non-negative i7 domain)
  const w0 = i8x16(13, 29, 47, 71, 19, 53, 89, 107, 17, 41, 79, 113, 23, 61, 97, 127);
  const w1 = i8x16(31, 67, 101, 11, 43, 83, 109, 7, 37, 73, 103, 19, 59, 97, 127, 5);
  const seed = i32x4(0x13579BDF, 0x2468ACE0, 0x55AA33CC, 0x77119933);

  const d0 = i32x4.relaxed_dot_i8x16_i7x16_add_s(s0, w0, seed);
  const d1 = i32x4.relaxed_dot_i8x16_i7x16_add_s(s1, w1, d0);

  // Mix with canonical lane select using bit-0 parity mask (strictly 0 or -1)
  const parity = v128.and(d1, i32x4.splat(1));
  const mask = i32x4.eq(parity, i32x4.splat(1));
  const rot = v128.xor(i32x4.shl(d1, 13), i32x4.shr_u(d1, 19));
  const mixed = i32x4.relaxed_laneselect(rot, d1, mask);

  const r0 = <u32>i32x4.extract_lane(mixed, 0) & 511;
  const r1 = <u32>i32x4.extract_lane(mixed, 1) & 511;
  const r2 = <u32>i32x4.extract_lane(mixed, 2) & 511;
  const r3 = <u32>i32x4.extract_lane(mixed, 3) & 511;

  store<u32>(outRowHashesPtr + 0, r0);
  store<u32>(outRowHashesPtr + 4, r1);
  store<u32>(outRowHashesPtr + 8, r2);
  store<u32>(outRowHashesPtr + 12, r3);

  const hi = <u64>(<u32>i32x4.extract_lane(mixed, 0) ^ <u32>i32x4.extract_lane(mixed, 2));
  const lo = <u64>(<u32>i32x4.extract_lane(mixed, 1) ^ <u32>i32x4.extract_lane(mixed, 3));
  return (hi << 32) | lo;
}
