// Wasm 3.0 Relaxed-SIMD Relational Execution Kernels
// All relaxed-SIMD ops are fed canonical deterministic operands so V8 and
// Wasmtime produce 100% bit-exact identical outputs on every CPU architecture.

/**
 * Evaluates a 4-row range + threshold predicate in parallel:
 *   (day >= loDay && day <= hiDay && qty >= minQty)
 * Uses Wasm 3.0 i32x4.relaxed_laneselect with canonical 0/-1 masks to pack
 * per-lane pass flags (1 or 0) into a 4-bit result mask!
 */
@inline
export function simdFilterOrders4(
  dayPtr: usize,
  qtyPtr: usize,
  loDay: i32,
  hiDay: i32,
  minQty: i32
): i32 {
  const vDay = v128.load(dayPtr);
  const vQty = v128.load(qtyPtr);

  const vLo = i32x4.splat(loDay);
  const vHi = i32x4.splat(hiDay);
  const vMinQ = i32x4.splat(minQty);

  const mGeLo = i32x4.ge_s(vDay, vLo);
  const mLeHi = i32x4.le_s(vDay, vHi);
  const mQty = i32x4.ge_s(vQty, vMinQ);

  // Combine masks via Wasm 3.0 relaxed_laneselect (canonical 0/-1 masks!)
  const zero = i32x4.splat(0);
  const mRange = i32x4.relaxed_laneselect(mLeHi, zero, mGeLo);
  const mAll = i32x4.relaxed_laneselect(mQty, zero, mRange);

  const bits = i32x4.splat(1);
  const pass = i32x4.relaxed_laneselect(bits, zero, mAll);

  return (
    (i32x4.extract_lane(pass, 0) << 0) |
    (i32x4.extract_lane(pass, 1) << 1) |
    (i32x4.extract_lane(pass, 2) << 2) |
    (i32x4.extract_lane(pass, 3) << 3)
  );
}

/**
 * Computes a 16-feature quantized dot-product relevance score between a product's
 * 16-byte signed feature vector and a 16-byte query profile (permuted by `permPtr`).
 * Uses Wasm 3.0 i8x16.relaxed_swizzle (indices in [0..15]) and
 * i32x4.relaxed_dot_i8x16_i7x16_add_s (weights strictly in [0..127]) -> 100% deterministic!
 */
@inline
export function simdScoreFeature16(
  featPtr: usize,
  weightPtr: usize,
  permPtr: usize,
  bias: i32
): i32 {
  const vFeat = v128.load(featPtr);
  const vPerm = v128.load(permPtr);
  const vWeight = v128.load(weightPtr);

  // Permute product feature vector according to query profile via relaxed_swizzle
  const vPermFeat = i8x16.relaxed_swizzle(vFeat, vPerm);
  const vAcc = i32x4.splat(0);
  // Multiply-accumulate 16 signed i8 features * 16 non-negative i7 weights -> 4 x i32 lanes
  const vDot = i32x4.relaxed_dot_i8x16_i7x16_add_s(vPermFeat, vWeight, vAcc);

  const sum =
    i32x4.extract_lane(vDot, 0) +
    i32x4.extract_lane(vDot, 1) +
    i32x4.extract_lane(vDot, 2) +
    i32x4.extract_lane(vDot, 3);
  return sum + bias;
}

/**
 * Updates a packed [min, max] f64 pair in-place using Wasm 3.0 f64x2.relaxed_min
 * and f64x2.relaxed_max. Inputs are strictly positive finite values -> 100% bit-exact!
 */
@inline
export function simdUpdateMinMaxF64(pairPtr: usize, val: f64): void {
  const cur = v128.load(pairPtr); // lane 0 = curMin, lane 1 = curMax
  const v = f64x2.splat(val);
  const vmin = f64x2.relaxed_min(cur, v);
  const vmax = f64x2.relaxed_max(cur, v);
  const updated = f64x2.replace_lane(vmin, 1, f64x2.extract_lane(vmax, 1));
  v128.store(pairPtr, updated);
}
