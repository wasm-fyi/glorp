// 16-dimensional SIMD128 Euclidean Metric & Vector Primitives

export const DIMS: i32 = 16; // 4 x f32x4 vectors per point
export const NUM_POINTS: i32 = 2048;
export const NUM_QUERIES: i32 = 128;

// Static aligned memory buffers
export const POINTS_BUF: usize = memory.data(NUM_POINTS * DIMS * 4);
export const QUERIES_BUF: usize = memory.data(NUM_QUERIES * DIMS * 4);

@inline
export function distSqSIMD(aPtr: usize, bPtr: usize): f32 {
  const d0 = f32x4.sub(v128.load(aPtr), v128.load(bPtr));
  const d1 = f32x4.sub(v128.load(aPtr + 16), v128.load(bPtr + 16));
  const d2 = f32x4.sub(v128.load(aPtr + 32), v128.load(bPtr + 32));
  const d3 = f32x4.sub(v128.load(aPtr + 48), v128.load(bPtr + 48));

  let acc = f32x4.add(
    f32x4.add(f32x4.mul(d0, d0), f32x4.mul(d1, d1)),
    f32x4.add(f32x4.mul(d2, d2), f32x4.mul(d3, d3))
  );
  // Horizontal sum of 4 f32 lanes
  const hi = i32x4.shuffle(acc, acc, 2, 3, 0, 1);
  acc = f32x4.add(acc, hi);
  const s1 = i32x4.shuffle(acc, acc, 1, 0, 3, 2);
  acc = f32x4.add(acc, s1);
  return f32x4.extract_lane(acc, 0);
}

@inline
export function accumPointSIMD(accPtr: usize, ptPtr: usize): void {
  v128.store(accPtr, f32x4.add(v128.load(accPtr), v128.load(ptPtr)));
  v128.store(accPtr + 16, f32x4.add(v128.load(accPtr + 16), v128.load(ptPtr + 16)));
  v128.store(accPtr + 32, f32x4.add(v128.load(accPtr + 32), v128.load(ptPtr + 32)));
  v128.store(accPtr + 48, f32x4.add(v128.load(accPtr + 48), v128.load(ptPtr + 48)));
}

@inline
export function scalePointSIMD(ptr: usize, invN: f32): void {
  const s = f32x4.splat(invN);
  v128.store(ptr, f32x4.mul(v128.load(ptr), s));
  v128.store(ptr + 16, f32x4.mul(v128.load(ptr + 16), s));
  v128.store(ptr + 32, f32x4.mul(v128.load(ptr + 32), s));
  v128.store(ptr + 48, f32x4.mul(v128.load(ptr + 48), s));
}
