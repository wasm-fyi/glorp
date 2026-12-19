// Wasm 3.0 Relaxed-SIMD Kernels for 2D KD-Segment Tree
// All relaxed-SIMD ops use canonical 0/-1 masks and [0..15] swizzle indices -> bit-exact!

@inline
export function simdStab4(
  x0Ptr: usize,
  y0Ptr: usize,
  x1Ptr: usize,
  y1Ptr: usize,
  qx: i32,
  qy: i32
): i32 {
  const vx0 = v128.load(x0Ptr);
  const vy0 = v128.load(y0Ptr);
  const vx1 = v128.load(x1Ptr);
  const vy1 = v128.load(y1Ptr);

  const vqx = i32x4.splat(qx);
  const vqy = i32x4.splat(qy);

  const m0 = i32x4.le_s(vx0, vqx);
  const m1 = i32x4.ge_s(vx1, vqx);
  const m2 = i32x4.le_s(vy0, vqy);
  const m3 = i32x4.ge_s(vy1, vqy);

  const zero = i32x4.splat(0);
  const one = i32x4.splat(1);
  const mx = i32x4.relaxed_laneselect(m1, zero, m0);
  const my = i32x4.relaxed_laneselect(m3, zero, m2);
  const mall = i32x4.relaxed_laneselect(my, zero, mx);
  const pass = i32x4.relaxed_laneselect(one, zero, mall);

  return (
    (i32x4.extract_lane(pass, 0) << 0) |
    (i32x4.extract_lane(pass, 1) << 1) |
    (i32x4.extract_lane(pass, 2) << 2) |
    (i32x4.extract_lane(pass, 3) << 3)
  );
}

@inline
export function simdWindowOverlap4(
  x0Ptr: usize,
  y0Ptr: usize,
  x1Ptr: usize,
  y1Ptr: usize,
  wx0: i32,
  wy0: i32,
  wx1: i32,
  wy1: i32
): i32 {
  const vx0 = v128.load(x0Ptr);
  const vy0 = v128.load(y0Ptr);
  const vx1 = v128.load(x1Ptr);
  const vy1 = v128.load(y1Ptr);

  const m0 = i32x4.le_s(vx0, i32x4.splat(wx1));
  const m1 = i32x4.ge_s(vx1, i32x4.splat(wx0));
  const m2 = i32x4.le_s(vy0, i32x4.splat(wy1));
  const m3 = i32x4.ge_s(vy1, i32x4.splat(wy0));

  const zero = i32x4.splat(0);
  const one = i32x4.splat(1);
  const mx = i32x4.relaxed_laneselect(m1, zero, m0);
  const my = i32x4.relaxed_laneselect(m3, zero, m2);
  const mall = i32x4.relaxed_laneselect(my, zero, mx);
  const pass = i32x4.relaxed_laneselect(one, zero, mall);

  return (
    (i32x4.extract_lane(pass, 0) << 0) |
    (i32x4.extract_lane(pass, 1) << 1) |
    (i32x4.extract_lane(pass, 2) << 2) |
    (i32x4.extract_lane(pass, 3) << 3)
  );
}

@inline
export function simdScoreRectTag(
  tagPtr: usize,
  permPtr: usize,
  weightPtr: usize
): i32 {
  const vTag = v128.load(tagPtr);
  const vPerm = v128.load(permPtr);
  const vWt = v128.load(weightPtr);
  const swz = i8x16.relaxed_swizzle(vTag, vPerm);
  const dot = i32x4.relaxed_dot_i8x16_i7x16_add_s(swz, vWt, i32x4.splat(0));
  return (
    i32x4.extract_lane(dot, 0) +
    i32x4.extract_lane(dot, 1) +
    i32x4.extract_lane(dot, 2) +
    i32x4.extract_lane(dot, 3)
  );
}
