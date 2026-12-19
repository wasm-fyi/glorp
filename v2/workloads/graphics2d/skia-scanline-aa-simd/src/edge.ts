export const WIDTH: i32 = 256;
export const HEIGHT: i32 = 256;
export const SUB_SHIFT: i32 = 2;
export const SUB_SCALE: i32 = 4; // 4x4 = 16x supersampling
export const SUB_HEIGHT: i32 = HEIGHT * SUB_SCALE;

export const MAX_EDGES: i32 = 8192;
// Each edge: x(i32), dxdy(i32), firstY(i32), lastY(i32), winding(i32), next(i32) -> 24 bytes
const EDGE_STRIDE: usize = 24;
const EDGE_BUF: usize = memory.data(MAX_EDGES * 24);
const BUCKET_HEADS: usize = memory.data(SUB_HEIGHT * 4);

let edgeCount: i32 = 0;
let startX: f32 = 0.0;
let startY: f32 = 0.0;
let curX: f32 = 0.0;
let curY: f32 = 0.0;
let hasContour: bool = false;

export function resetEdges(): void {
  edgeCount = 0;
  hasContour = false;
  memory.fill(BUCKET_HEADS, 0xFF, <usize>(SUB_HEIGHT * 4)); // fill with -1 (0xFFFFFFFF)
}

@inline
export function getEdgeX(idx: i32): i32 {
  return load<i32>(EDGE_BUF + <usize>idx * EDGE_STRIDE);
}
@inline
export function setEdgeX(idx: i32, v: i32): void {
  store<i32>(EDGE_BUF + <usize>idx * EDGE_STRIDE, v);
}
@inline
export function getEdgeDx(idx: i32): i32 {
  return load<i32>(EDGE_BUF + <usize>idx * EDGE_STRIDE + 4);
}
@inline
export function getEdgeFirstY(idx: i32): i32 {
  return load<i32>(EDGE_BUF + <usize>idx * EDGE_STRIDE + 8);
}
@inline
export function getEdgeLastY(idx: i32): i32 {
  return load<i32>(EDGE_BUF + <usize>idx * EDGE_STRIDE + 12);
}
@inline
export function getEdgeWinding(idx: i32): i32 {
  return load<i32>(EDGE_BUF + <usize>idx * EDGE_STRIDE + 16);
}
@inline
export function getEdgeNext(idx: i32): i32 {
  return load<i32>(EDGE_BUF + <usize>idx * EDGE_STRIDE + 20);
}
@inline
export function setEdgeNext(idx: i32, v: i32): void {
  store<i32>(EDGE_BUF + <usize>idx * EDGE_STRIDE + 20, v);
}
@inline
export function getBucketHead(sy: i32): i32 {
  return load<i32>(BUCKET_HEADS + (<usize>sy << 2));
}

function addSegment(x0: f32, y0: f32, x1: f32, y1: f32): void {
  if (edgeCount >= MAX_EDGES) return;
  // Convert to 4x supersampled coordinates
  let sx0 = x0 * <f32>SUB_SCALE;
  let sy0 = y0 * <f32>SUB_SCALE;
  let sx1 = x1 * <f32>SUB_SCALE;
  let sy1 = y1 * <f32>SUB_SCALE;

  let winding: i32 = 1;
  if (sy0 > sy1) {
    const tx = sx0; sx0 = sx1; sx1 = tx;
    const ty = sy0; sy0 = sy1; sy1 = ty;
    winding = -1;
  }

  let firstY = <i32>Mathf.ceil(sy0 - <f32>0.5);
  let lastY = <i32>Mathf.ceil(sy1 - <f32>0.5) - 1;
  if (lastY < firstY) return;
  if (lastY < 0 || firstY >= SUB_HEIGHT) return;

  const dy = sy1 - sy0;
  if (dy < <f32>1e-5) return;
  const slope = (sx1 - sx0) / dy;

  if (firstY < 0) firstY = 0;
  if (lastY >= SUB_HEIGHT) lastY = SUB_HEIGHT - 1;
  if (lastY < firstY) return;

  const yStartCenter = <f32>firstY + <f32>0.5;
  const xAtStart = sx0 + (yStartCenter - sy0) * slope;

  // Store 16.16 fixed-point in subpixel coordinates
  const xFix = <i32>Mathf.round(xAtStart * <f32>65536.0);
  const dxFix = <i32>Mathf.round(slope * <f32>65536.0);

  const idx = edgeCount++;
  const base = EDGE_BUF + <usize>idx * EDGE_STRIDE;
  store<i32>(base, xFix);
  store<i32>(base + 4, dxFix);
  store<i32>(base + 8, firstY);
  store<i32>(base + 12, lastY);
  store<i32>(base + 16, winding);

  const head = load<i32>(BUCKET_HEADS + (<usize>firstY << 2));
  store<i32>(base + 20, head);
  store<i32>(BUCKET_HEADS + (<usize>firstY << 2), idx);
}

export function pathMoveTo(x: f32, y: f32): void {
  if (hasContour) {
    pathClose();
  }
  startX = x;
  startY = y;
  curX = x;
  curY = y;
  hasContour = true;
}

export function pathLineTo(x: f32, y: f32): void {
  if (!hasContour) {
    pathMoveTo(x, y);
    return;
  }
  addSegment(curX, curY, x, y);
  curX = x;
  curY = y;
}

function flattenCubic(
  x0: f32, y0: f32,
  x1: f32, y1: f32,
  x2: f32, y2: f32,
  x3: f32, y3: f32,
  depth: i32
): void {
  if (depth >= 7) {
    addSegment(x0, y0, x3, y3);
    return;
  }
  const dx = x3 - x0;
  const dy = y3 - y0;
  const d1 = Mathf.abs((x1 - x3) * dy - (y1 - y3) * dx);
  const d2 = Mathf.abs((x2 - x3) * dy - (y2 - y3) * dx);
  const lenSq = dx * dx + dy * dy;
  const tolSq = <f32>0.0625 * lenSq;
  if ((d1 + d2) * (d1 + d2) <= tolSq) {
    addSegment(x0, y0, x3, y3);
    return;
  }
  const x01 = (x0 + x1) * <f32>0.5;
  const y01 = (y0 + y1) * <f32>0.5;
  const x12 = (x1 + x2) * <f32>0.5;
  const y12 = (y1 + y2) * <f32>0.5;
  const x23 = (x2 + x3) * <f32>0.5;
  const y23 = (y2 + y3) * <f32>0.5;
  const x012 = (x01 + x12) * <f32>0.5;
  const y012 = (y01 + y12) * <f32>0.5;
  const x123 = (x12 + x23) * <f32>0.5;
  const y123 = (y12 + y23) * <f32>0.5;
  const xm = (x012 + x123) * <f32>0.5;
  const ym = (y012 + y123) * <f32>0.5;
  flattenCubic(x0, y0, x01, y01, x012, y012, xm, ym, depth + 1);
  flattenCubic(xm, ym, x123, y123, x23, y23, x3, y3, depth + 1);
}

export function pathCubicTo(x1: f32, y1: f32, x2: f32, y2: f32, x3: f32, y3: f32): void {
  if (!hasContour) {
    pathMoveTo(x1, y1);
  }
  flattenCubic(curX, curY, x1, y1, x2, y2, x3, y3, 0);
  curX = x3;
  curY = y3;
}

export function pathClose(): void {
  if (hasContour) {
    addSegment(curX, curY, startX, startY);
    curX = startX;
    curY = startY;
    hasContour = false;
  }
}
