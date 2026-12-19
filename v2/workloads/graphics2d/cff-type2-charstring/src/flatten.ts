// Adaptive Cubic Bezier Flattener & SIMD128 Scanline Coverage Rasterizer

import { hintMapX, hintMapY } from "./hints";

export const MAX_VERTS: i32 = 4096;
export const MAX_EDGES: i32 = 4096;
export const RASTER_W: i32 = 48;
export const RASTER_H: i32 = 48;

// Flattened polyline vertex ring: x (f32), y (f32), contourEnd (u32), pad (u32) = 16 bytes
const VERT_BUF: usize = memory.data(MAX_VERTS * 16);
// Edge segments for rasterizer: x0, y0, x1, y1 (16 bytes each)
const EDGE_BUF: usize = memory.data(MAX_EDGES * 16);
// Scanline winding buffer: RASTER_W * RASTER_H * 4 bytes (f32)
const ACCUM_BUF: usize = memory.data(RASTER_W * RASTER_H * 4);
// Quantized alpha output: RASTER_W * RASTER_H bytes (u8)
const PIXEL_BUF: usize = memory.data(RASTER_W * RASTER_H);

let vertCount: i32 = 0;
let edgeCount: i32 = 0;
let contourStartIdx: i32 = 0;
let hasOpenContour: bool = false;
let curRawX: f32 = 0.0;
let curRawY: f32 = 0.0;
let curHintX: f32 = 0.0;
let curHintY: f32 = 0.0;
let applyHints: bool = true;
let glyphWidth: f32 = 500.0;
let hasWidth: bool = false;

export function pathReset(useHints: bool, defaultWidth: f32): void {
  vertCount = 0;
  edgeCount = 0;
  contourStartIdx = 0;
  hasOpenContour = false;
  curRawX = 0.0;
  curRawY = 0.0;
  curHintX = 0.0;
  curHintY = 0.0;
  applyHints = useHints;
  glyphWidth = defaultWidth;
  hasWidth = false;
}

export function setGlyphWidth(w: f32): void {
  if (!hasWidth) {
    glyphWidth = w;
    hasWidth = true;
  }
}

export function getHasWidth(): bool {
  return hasWidth;
}

export function getGlyphWidth(): f32 {
  return glyphWidth;
}

@inline
function mapPtX(x: f32): f32 {
  return applyHints ? hintMapX(x) : x;
}

@inline
function mapPtY(y: f32): f32 {
  return applyHints ? hintMapY(y) : y;
}

@inline
function pushVertex(x: f32, y: f32): void {
  if (vertCount >= MAX_VERTS) return;
  const off = <usize>vertCount * 16;
  store<f32>(VERT_BUF + off, x);
  store<f32>(VERT_BUF + off + 4, y);
  store<u32>(VERT_BUF + off + 8, 0);
  vertCount++;
}

@inline
function pushEdge(x0: f32, y0: f32, x1: f32, y1: f32): void {
  if (edgeCount >= MAX_EDGES || Mathf.abs(y1 - y0) < 1e-6) return;
  const off = <usize>edgeCount * 16;
  store<f32>(EDGE_BUF + off, x0);
  store<f32>(EDGE_BUF + off + 4, y0);
  store<f32>(EDGE_BUF + off + 8, x1);
  store<f32>(EDGE_BUF + off + 12, y1);
  edgeCount++;
}

export function pathCloseContour(): void {
  if (!hasOpenContour || vertCount <= contourStartIdx) return;
  const firstOff = <usize>contourStartIdx * 16;
  const lastOff = <usize>(vertCount - 1) * 16;
  const x0 = load<f32>(VERT_BUF + lastOff);
  const y0 = load<f32>(VERT_BUF + lastOff + 4);
  const x1 = load<f32>(VERT_BUF + firstOff);
  const y1 = load<f32>(VERT_BUF + firstOff + 4);
  pushEdge(x0, y0, x1, y1);
  store<u32>(VERT_BUF + lastOff + 8, 1);
  hasOpenContour = false;
}

export function pathMoveTo(dx: f32, dy: f32): void {
  pathCloseContour();
  curRawX += dx;
  curRawY += dy;
  curHintX = mapPtX(curRawX);
  curHintY = mapPtY(curRawY);
  contourStartIdx = vertCount;
  hasOpenContour = true;
  pushVertex(curHintX, curHintY);
}

export function pathLineTo(dx: f32, dy: f32): void {
  const prevX = curHintX;
  const prevY = curHintY;
  curRawX += dx;
  curRawY += dy;
  curHintX = mapPtX(curRawX);
  curHintY = mapPtY(curRawY);
  pushVertex(curHintX, curHintY);
  pushEdge(prevX, prevY, curHintX, curHintY);
}

function flattenCubicRecursive(
  x0: f32, y0: f32,
  x1: f32, y1: f32,
  x2: f32, y2: f32,
  x3: f32, y3: f32,
  depth: i32
): void {
  const dx = x3 - x0;
  const dy = y3 - y0;
  const d2 = Mathf.abs((x1 - x3) * dy - (y1 - y3) * dx);
  const d3 = Mathf.abs((x2 - x3) * dy - (y2 - y3) * dx);
  const len2 = dx * dx + dy * dy;

  // Flatness tolerance = 0.35 font units
  if (depth >= 7 || (d2 + d3) * (d2 + d3) <= 0.1225 * len2 + 0.01) {
    const prevOff = <usize>(vertCount - 1) * 16;
    const px = load<f32>(VERT_BUF + prevOff);
    const py = load<f32>(VERT_BUF + prevOff + 4);
    pushVertex(x3, y3);
    pushEdge(px, py, x3, y3);
    return;
  }

  const x01: f32 = <f32>0.5 * (x0 + x1);
  const y01: f32 = <f32>0.5 * (y0 + y1);
  const x12: f32 = <f32>0.5 * (x1 + x2);
  const y12: f32 = <f32>0.5 * (y1 + y2);
  const x23: f32 = <f32>0.5 * (x2 + x3);
  const y23: f32 = <f32>0.5 * (y2 + y3);
  const x012: f32 = <f32>0.5 * (x01 + x12);
  const y012: f32 = <f32>0.5 * (y01 + y12);
  const x123: f32 = <f32>0.5 * (x12 + x23);
  const y123: f32 = <f32>0.5 * (y12 + y23);
  const x0123: f32 = <f32>0.5 * (x012 + x123);
  const y0123: f32 = <f32>0.5 * (y012 + y123);

  flattenCubicRecursive(x0, y0, x01, y01, x012, y012, x0123, y0123, depth + 1);
  flattenCubicRecursive(x0123, y0123, x123, y123, x23, y23, x3, y3, depth + 1);
}

export function pathCurveTo(
  dx1: f32, dy1: f32,
  dx2: f32, dy2: f32,
  dx3: f32, dy3: f32
): void {
  const x0 = curHintX;
  const y0 = curHintY;
  const rx1 = curRawX + dx1;
  const ry1 = curRawY + dy1;
  const rx2 = rx1 + dx2;
  const ry2 = ry1 + dy2;
  const rx3 = rx2 + dx3;
  const ry3 = ry2 + dy3;

  const hx1 = mapPtX(rx1);
  const hy1 = mapPtY(ry1);
  const hx2 = mapPtX(rx2);
  const hy2 = mapPtY(ry2);
  const hx3 = mapPtX(rx3);
  const hy3 = mapPtY(ry3);

  curRawX = rx3;
  curRawY = ry3;
  curHintX = hx3;
  curHintY = hy3;

  flattenCubicRecursive(x0, y0, hx1, hy1, hx2, hy2, hx3, hy3, 0);
}

export function getCurRawX(): f32 {
  return curRawX;
}

export function getCurRawY(): f32 {
  return curRawY;
}

// Compute SIMD128 bounding box + signed area + 48x48 scanline non-zero winding rasterization
export function evaluatePathAndRasterize(scalePx: f32): u64 {
  pathCloseContour();

  let minX: f32 = 1e9;
  let minY: f32 = 1e9;
  let maxX: f32 = -1e9;
  let maxY: f32 = -1e9;

  for (let i: i32 = 0; i < vertCount; i++) {
    const off = <usize>i * 16;
    const x = load<f32>(VERT_BUF + off);
    const y = load<f32>(VERT_BUF + off + 4);
    if (x < minX) minX = x;
    if (y < minY) minY = y;
    if (x > maxX) maxX = x;
    if (y > maxY) maxY = y;
  }

  let area2: f32 = 0.0;
  for (let e: i32 = 0; e < edgeCount; e++) {
    const off = <usize>e * 16;
    const x0 = load<f32>(EDGE_BUF + off);
    const y0 = load<f32>(EDGE_BUF + off + 4);
    const x1 = load<f32>(EDGE_BUF + off + 8);
    const y1 = load<f32>(EDGE_BUF + off + 12);
    area2 += x0 * y1 - x1 * y0;
  }

  // Clear accumulation buffer via SIMD128
  const vZero = f32x4.splat(0.0);
  const totalPixels = RASTER_W * RASTER_H;
  for (let p: i32 = 0; p < totalPixels; p += 4) {
    v128.store(ACCUM_BUF + <usize>p * 4, vZero);
  }

  // 4-subpixel scanline winding coverage
  const ox: f32 = 4.0;
  const oy: f32 = 10.0;
  for (let py: i32 = 0; py < RASTER_H; py++) {
    const rowOff = ACCUM_BUF + <usize>(py * RASTER_W) * 4;
    for (let sub: i32 = 0; sub < 4; sub++) {
      const sy = (<f32>py + (<f32>sub + 0.5) * 0.25 - oy) / scalePx;
      for (let e: i32 = 0; e < edgeCount; e++) {
        const off = <usize>e * 16;
        let x0 = load<f32>(EDGE_BUF + off);
        let y0 = load<f32>(EDGE_BUF + off + 4);
        let x1 = load<f32>(EDGE_BUF + off + 8);
        let y1 = load<f32>(EDGE_BUF + off + 12);

        let dir: f32 = 0.25;
        if (y0 > y1) {
          const tx = x0; x0 = x1; x1 = tx;
          const ty = y0; y0 = y1; y1 = ty;
          dir = -0.25;
        }
        if (sy <= y0 || sy > y1) continue;
        const t = (sy - y0) / (y1 - y0);
        const ix = (x0 + t * (x1 - x0)) * scalePx + ox;
        let px = <i32>Mathf.floor(ix);
        if (px < 0) px = 0;
        if (px < RASTER_W) {
          const pOff = rowOff + <usize>px * 4;
          store<f32>(pOff, load<f32>(pOff) + dir);
        }
      }
    }
  }

  // Prefix-sum across rows + SIMD128 clamp & trunc_sat_f32x4_s to 8-bit coverage
  const v255 = f32x4.splat(255.0);
  const vHalf = f32x4.splat(0.5);
  let h: u64 = 14695981039346656037;

  for (let py: i32 = 0; py < RASTER_H; py++) {
    let winding: f32 = 0.0;
    const rowOff = ACCUM_BUF + <usize>(py * RASTER_W) * 4;
    for (let px: i32 = 0; px < RASTER_W; px++) {
      const pOff = rowOff + <usize>px * 4;
      winding += load<f32>(pOff);
      store<f32>(pOff, Mathf.min(1.0, Mathf.abs(winding)));
    }
    const pixOff = PIXEL_BUF + <usize>(py * RASTER_W);
    for (let px: i32 = 0; px < RASTER_W; px += 4) {
      const cov = v128.load(rowOff + <usize>px * 4);
      const q = i32x4.trunc_sat_f32x4_s(f32x4.add(f32x4.mul(cov, v255), vHalf));
      const p0 = <u8>i32x4.extract_lane(q, 0);
      const p1 = <u8>i32x4.extract_lane(q, 1);
      const p2 = <u8>i32x4.extract_lane(q, 2);
      const p3 = <u8>i32x4.extract_lane(q, 3);
      store<u8>(pixOff + <usize>px + 0, p0);
      store<u8>(pixOff + <usize>px + 1, p1);
      store<u8>(pixOff + <usize>px + 2, p2);
      store<u8>(pixOff + <usize>px + 3, p3);
      const packed: u32 = (<u32>p0) | ((<u32>p1) << 8) | ((<u32>p2) << 16) | ((<u32>p3) << 24);
      h ^= <u64>packed;
      h *= 1099511628211;
    }
  }

  h ^= <u64><u32>vertCount;
  h *= 1099511628211;
  h ^= <u64><u32><i32>(area2 * 0.5);
  h *= 1099511628211;
  h ^= <u64><u32><i32>(maxX - minX + maxY - minY);
  h *= 1099511628211;
  return h;
}
