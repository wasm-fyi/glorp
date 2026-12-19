// Wasm 3.0 Relaxed-SIMD Kernels for 16D FLANN KD-Tree Forest
// Coordinates are stored in [0..127] (non-negative i7) so
// i32x4.relaxed_dot_i8x16_i7x16_add_s is 100% deterministic across V8 & Wasmtime.

@inline
export function simdDot16(aPtr: usize, bPtr: usize): i32 {
  const va = v128.load(aPtr);
  const vb = v128.load(bPtr);
  const vDot = i32x4.relaxed_dot_i8x16_i7x16_add_s(va, vb, i32x4.splat(0));
  return (
    i32x4.extract_lane(vDot, 0) +
    i32x4.extract_lane(vDot, 1) +
    i32x4.extract_lane(vDot, 2) +
    i32x4.extract_lane(vDot, 3)
  );
}

@inline
export function simdNormSq16(pPtr: usize): i32 {
  return simdDot16(pPtr, pPtr);
}

@inline
export function simdL2Sq16(
  pPtr: usize,
  qPtr: usize,
  pNormSq: i32,
  qNormSq: i32
): i32 {
  const dot = simdDot16(pPtr, qPtr);
  return pNormSq + qNormSq - (dot << 1);
}

@inline
export function simdMin4WithIdx(valsPtr: usize): i32 {
  const v = v128.load(valsPtr);
  const v01 = i32x4.shuffle(v, v, 1, 0, 3, 2);
  const cmp0 = i32x4.lt_s(v, v01);
  const min0 = i32x4.relaxed_laneselect(v, v01, cmp0);
  const min01 = i32x4.extract_lane(min0, 0);
  const min23 = i32x4.extract_lane(min0, 2);
  return min01 < min23 ? min01 : min23;
}

@inline
export function simdPermute16Digest(pPtr: usize, permPtr: usize, wtPtr: usize): i32 {
  const vp = v128.load(pPtr);
  const vperm = v128.load(permPtr);
  const vwt = v128.load(wtPtr);
  const swz = i8x16.relaxed_swizzle(vp, vperm);
  const dot = i32x4.relaxed_dot_i8x16_i7x16_add_s(swz, vwt, i32x4.splat(0));
  return (
    i32x4.extract_lane(dot, 0) +
    i32x4.extract_lane(dot, 1) +
    i32x4.extract_lane(dot, 2) +
    i32x4.extract_lane(dot, 3)
  );
}
