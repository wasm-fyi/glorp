import { CLIP_THRESH } from "./arena";

/**
 * Applies symmetric ADC hard-clipping across `n` samples using Wasm 3.0
 * relaxed-SIMD min/max (`f32x4.relaxed_min` / `f32x4.relaxed_max`) and
 * returns the total count of clipped samples.
 */
export function simdHardClipTrack(srcPtr: usize, dstPtr: usize, n: i32): i32 {
  const vlo = f32x4.splat(-CLIP_THRESH);
  const vhi = f32x4.splat(CLIP_THRESH);
  const vabsHi = f32x4.splat(CLIP_THRESH - 0.0005);
  const ones = i32x4.splat(1);
  const zeros = i32x4.splat(0);
  let clippedVec = i32x4.splat(0);

  let i: i32 = 0;
  while (i + 4 <= n) {
    const off = <usize>(i << 2);
    const v = v128.load(srcPtr + off);
    const clamped = f32x4.relaxed_min(f32x4.relaxed_max(v, vlo), vhi);
    v128.store(dstPtr + off, clamped);
    const mask = f32x4.ge(f32x4.abs(v), vabsHi);
    const hit = i32x4.relaxed_laneselect(ones, zeros, mask);
    clippedVec = i32x4.add(clippedVec, hit);
    i += 4;
  }

  let count =
    i32x4.extract_lane(clippedVec, 0) +
    i32x4.extract_lane(clippedVec, 1) +
    i32x4.extract_lane(clippedVec, 2) +
    i32x4.extract_lane(clippedVec, 3);

  while (i < n) {
    let v = load<f32>(srcPtr + <usize>(i << 2));
    if (v >= CLIP_THRESH - 0.0005 || v <= -(CLIP_THRESH - 0.0005)) count++;
    if (v > CLIP_THRESH) v = CLIP_THRESH;
    if (v < -CLIP_THRESH) v = -CLIP_THRESH;
    store<f32>(dstPtr + <usize>(i << 2), v);
    i++;
  }
  return count;
}

/**
 * Evaluates a cubic Hermite arc across a clipped interval [s..e-1] using
 * Horner's form in 4-wide relaxed-SIMD FMA (`f32x4.relaxed_madd`):
 *   p(t) = ((c3 * t + c2) * t + c1) * t + c0
 * where t = (k + 0.5) / span.
 */
export function simdEvalCubicHermite(
  outPtr: usize,
  s: i32,
  e: i32,
  y0: f32,
  y1: f32,
  m0dx: f32,
  m1dx: f32
): f32 {
  const span = <f32>(e - s + 1);
  const invSpan = <f32>1.0 / span;

  // Convert Hermite basis to monomial cubic c3*t^3 + c2*t^2 + c1*t + c0
  const dy = y1 - y0;
  const c0 = y0;
  const c1 = m0dx;
  const c2 = <f32>3.0 * dy - <f32>2.0 * m0dx - m1dx;
  const c3 = <f32>-2.0 * dy + m0dx + m1dx;

  const vc0 = f32x4.splat(c0);
  const vc1 = f32x4.splat(c1);
  const vc2 = f32x4.splat(c2);
  const vc3 = f32x4.splat(c3);
  const vstep = f32x4.splat(<f32>4.0 * invSpan);
  let vt = f32x4.mul(f32x4(1.0, 2.0, 3.0, 4.0), f32x4.splat(invSpan));

  let peakMag: f32 = 0.0;
  let k: i32 = s;
  while (k + 4 <= e) {
    let p = f32x4.relaxed_madd(vc3, vt, vc2);
    p = f32x4.relaxed_madd(p, vt, vc1);
    p = f32x4.relaxed_madd(p, vt, vc0);
    v128.store(outPtr + <usize>(k << 2), p);

    const ap = f32x4.abs(p);
    const m0 = f32x4.extract_lane(ap, 0);
    const m1 = f32x4.extract_lane(ap, 1);
    const m2 = f32x4.extract_lane(ap, 2);
    const m3 = f32x4.extract_lane(ap, 3);
    if (m0 > peakMag) peakMag = m0;
    if (m1 > peakMag) peakMag = m1;
    if (m2 > peakMag) peakMag = m2;
    if (m3 > peakMag) peakMag = m3;

    vt = f32x4.add(vt, vstep);
    k += 4;
  }

  let idx = k - s + 1;
  while (k < e) {
    const t = <f32>idx * invSpan;
    const p = ((c3 * t + c2) * t + c1) * t + c0;
    store<f32>(outPtr + <usize>(k << 2), p);
    const ap = Mathf.abs(p);
    if (ap > peakMag) peakMag = ap;
    k++;
    idx++;
  }
  return peakMag;
}

/**
 * Vectorized MSE accumulation between `aPtr` and `bPtr` using f32x4.relaxed_madd.
 */
export function simdComputeMse(aPtr: usize, bPtr: usize, start: i32, end: i32): f64 {
  let acc = f32x4.splat(0.0);
  let i = start;
  while (i + 4 <= end) {
    const va = v128.load(aPtr + <usize>(i << 2));
    const vb = v128.load(bPtr + <usize>(i << 2));
    const diff = f32x4.sub(va, vb);
    acc = f32x4.relaxed_madd(diff, diff, acc);
    i += 4;
  }
  let sum: f64 =
    <f64>f32x4.extract_lane(acc, 0) +
    <f64>f32x4.extract_lane(acc, 1) +
    <f64>f32x4.extract_lane(acc, 2) +
    <f64>f32x4.extract_lane(acc, 3);
  while (i < end) {
    const d = <f64>(load<f32>(aPtr + <usize>(i << 2)) - load<f32>(bPtr + <usize>(i << 2)));
    sum += d * d;
    i++;
  }
  return sum / <f64>(end - start);
}
