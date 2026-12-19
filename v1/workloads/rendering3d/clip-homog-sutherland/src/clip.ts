export const STRIDE_FLOATS: i32 = 9;
export const STRIDE_BYTES: i32 = STRIDE_FLOATS * 4;
export const MAX_POLY_VERTS: i32 = 16;
export const W_EPS: f32 = 1e-4;

// Ping-pong clip rings + output NDC triangle buffer (all static zero-GC buffers)
export const RING_A_PTR: usize = memory.data(MAX_POLY_VERTS * STRIDE_BYTES);
export const RING_B_PTR: usize = memory.data(MAX_POLY_VERTS * STRIDE_BYTES);
export const OUT_NDC_PTR: usize = memory.data(MAX_POLY_VERTS * STRIDE_BYTES);

@inline
export function setVertex(
  base: usize,
  idx: i32,
  x: f32, y: f32, z: f32, w: f32,
  u: f32, v: f32, r: f32, g: f32, b: f32
): void {
  const p = base + <usize>(idx * STRIDE_BYTES);
  store<f32>(p, x);
  store<f32>(p + 4, y);
  store<f32>(p + 8, z);
  store<f32>(p + 12, w);
  store<f32>(p + 16, u);
  store<f32>(p + 20, v);
  store<f32>(p + 24, r);
  store<f32>(p + 28, g);
  store<f32>(p + 32, b);
}

@inline
function copyVertex(dstBase: usize, dstIdx: i32, srcBase: usize, srcIdx: i32): void {
  const dp = dstBase + <usize>(dstIdx * STRIDE_BYTES);
  const sp = srcBase + <usize>(srcIdx * STRIDE_BYTES);
  for (let i: i32 = 0; i < STRIDE_FLOATS; i++) {
    const off = <usize>(i * 4);
    store<f32>(dp + off, load<f32>(sp + off));
  }
}

@inline
function lerpVertex(dstBase: usize, dstIdx: i32, srcBase: usize, i0: i32, i1: i32, t: f32): void {
  const dp = dstBase + <usize>(dstIdx * STRIDE_BYTES);
  const p0 = srcBase + <usize>(i0 * STRIDE_BYTES);
  const p1 = srcBase + <usize>(i1 * STRIDE_BYTES);
  for (let i: i32 = 0; i < STRIDE_FLOATS; i++) {
    const off = <usize>(i * 4);
    const a = load<f32>(p0 + off);
    const b = load<f32>(p1 + off);
    store<f32>(dp + off, a + t * (b - a));
  }
}

@inline
function planeDistance(base: usize, idx: i32, planeId: i32): f32 {
  const p = base + <usize>(idx * STRIDE_BYTES);
  const x = load<f32>(p);
  const y = load<f32>(p + 4);
  const z = load<f32>(p + 8);
  const w = load<f32>(p + 12);
  if (planeId == 0) return w - W_EPS; // W-plane singularity guard
  if (planeId == 1) return w + x;     // left:  x >= -w
  if (planeId == 2) return w - x;     // right: x <= +w
  if (planeId == 3) return w + y;     // bottom: y >= -w
  if (planeId == 4) return w - y;     // top:    y <= +w
  if (planeId == 5) return w + z;     // near:   z >= -w
  return w - z;                       // far:    z <= +w
}

@inline
export function computeOutcode(base: usize, idx: i32): i32 {
  const p = base + <usize>(idx * STRIDE_BYTES);
  const x = load<f32>(p);
  const y = load<f32>(p + 4);
  const z = load<f32>(p + 8);
  const w = load<f32>(p + 12);
  let code: i32 = 0;
  if (w < W_EPS) code |= 1;
  if (w + x < 0.0) code |= 2;
  if (w - x < 0.0) code |= 4;
  if (w + y < 0.0) code |= 8;
  if (w - y < 0.0) code |= 16;
  if (w + z < 0.0) code |= 32;
  if (w - z < 0.0) code |= 64;
  return code;
}

function clipAgainstPlane(src: usize, count: i32, dst: usize, planeId: i32): i32 {
  if (count < 3) return 0;
  let outCount: i32 = 0;
  let prevIdx: i32 = count - 1;
  let prevD: f32 = planeDistance(src, prevIdx, planeId);
  let prevIn: bool = prevD >= 0.0;

  for (let curIdx: i32 = 0; curIdx < count; curIdx++) {
    const curD: f32 = planeDistance(src, curIdx, planeId);
    const curIn: bool = curD >= 0.0;

    if (curIn != prevIn) {
      const denom = prevD - curD;
      let t: f32 = 0.0;
      if (Mathf.abs(denom) > 1e-12) {
        t = prevD / denom;
        if (t < 0.0) t = 0.0;
        if (t > 1.0) t = 1.0;
      }
      if (outCount < MAX_POLY_VERTS) {
        lerpVertex(dst, outCount, src, prevIdx, curIdx, t);
        outCount++;
      }
    }

    if (curIn && outCount < MAX_POLY_VERTS) {
      copyVertex(dst, outCount, src, curIdx);
      outCount++;
    }

    prevIdx = curIdx;
    prevD = curD;
    prevIn = curIn;
  }
  return outCount;
}

/**
 * Clips the triangle stored in RING_A_PTR[0..2] against the W-plane and 6 frustum planes.
 * Writes NDC-projected clipped polygon vertices into OUT_NDC_PTR and returns vertex count (0 or >= 3).
 */
export function clipTriangleHomogeneous(): i32 {
  const c0 = computeOutcode(RING_A_PTR, 0);
  const c1 = computeOutcode(RING_A_PTR, 1);
  const c2 = computeOutcode(RING_A_PTR, 2);

  // Trivial reject when all 3 vertices violate a common half-space
  if ((c0 & c1 & c2) != 0) {
    return 0;
  }

  let count: i32 = 3;
  let src: usize = RING_A_PTR;
  let dst: usize = RING_B_PTR;

  const anyMask = c0 | c1 | c2;
  if (anyMask != 0) {
    // Stage 0: W-plane singularity guard MUST run before any perspective divide
    if ((anyMask & 1) != 0) {
      count = clipAgainstPlane(src, count, dst, 0);
      if (count < 3) return 0;
      const tmp = src; src = dst; dst = tmp;
    }
    // Stages 1..6: 6 frustum planes in 4D homogeneous clip space
    for (let pid: i32 = 1; pid <= 6; pid++) {
      if ((anyMask & (1 << pid)) != 0) {
        count = clipAgainstPlane(src, count, dst, pid);
        if (count < 3) return 0;
        const tmp = src; src = dst; dst = tmp;
      }
    }
  }

  // Safe perspective divide (w >= W_EPS guaranteed!) -> OUT_NDC_PTR
  for (let i: i32 = 0; i < count; i++) {
    const sp = src + <usize>(i * STRIDE_BYTES);
    const dp = OUT_NDC_PTR + <usize>(i * STRIDE_BYTES);
    const x = load<f32>(sp);
    const y = load<f32>(sp + 4);
    const z = load<f32>(sp + 8);
    const w = load<f32>(sp + 12);
    const invW: f32 = 1.0 / w;
    store<f32>(dp, x * invW);
    store<f32>(dp + 4, y * invW);
    store<f32>(dp + 8, z * invW);
    store<f32>(dp + 12, w);
    store<f32>(dp + 16, load<f32>(sp + 16) * invW);
    store<f32>(dp + 20, load<f32>(sp + 20) * invW);
    store<f32>(dp + 24, load<f32>(sp + 24));
    store<f32>(dp + 28, load<f32>(sp + 28));
    store<f32>(dp + 32, load<f32>(sp + 32));
  }
  return count;
}
