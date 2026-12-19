import "./abort";
import { pathClose, pathCubicTo, pathLineTo, pathMoveTo, resetEdges, WIDTH, HEIGHT } from "./edge";
import { BLEND_MULTIPLY, BLEND_SCREEN, BLEND_SRC_OVER, clearFramebuffer, FRAMEBUF } from "./blend";
import { FILL_EVENODD, FILL_NONZERO, rasterizeSuperSampled } from "./raster";

function addRoundedRect(x: f32, y: f32, w: f32, h: f32, r: f32): void {
  const k: f32 = <f32>0.55228475 * r;
  pathMoveTo(x + r, y);
  pathLineTo(x + w - r, y);
  pathCubicTo(x + w - r + k, y, x + w, y + r - k, x + w, y + r);
  pathLineTo(x + w, y + h - r);
  pathCubicTo(x + w, y + h - r + k, x + w - r + k, y + h, x + w - r, y + h);
  pathLineTo(x + r, y + h);
  pathCubicTo(x + r - k, y + h, x, y + h - r + k, x, y + h - r);
  pathLineTo(x, y + r);
  pathCubicTo(x, y + r - k, x + r - k, y, x + r, y);
  pathClose();
}

function addCircle(cx: f32, cy: f32, r: f32, cw: bool): void {
  const k: f32 = <f32>0.55228475 * r;
  if (cw) {
    pathMoveTo(cx + r, cy);
    pathCubicTo(cx + r, cy + k, cx + k, cy + r, cx, cy + r);
    pathCubicTo(cx - k, cy + r, cx - r, cy + k, cx - r, cy);
    pathCubicTo(cx - r, cy - k, cx - k, cy - r, cx, cy - r);
    pathCubicTo(cx + k, cy - r, cx + r, cy - k, cx + r, cy);
  } else {
    pathMoveTo(cx + r, cy);
    pathCubicTo(cx + r, cy - k, cx + k, cy - r, cx, cy - r);
    pathCubicTo(cx - k, cy - r, cx - r, cy - k, cx - r, cy);
    pathCubicTo(cx - r, cy + k, cx - k, cy + r, cx, cy + r);
    pathCubicTo(cx + k, cy + r, cx + r, cy + k, cx + r, cy);
  }
  pathClose();
}

function addStar(cx: f32, cy: f32, rOut: f32, rIn: f32, points: i32, rot: f32): void {
  const step: f32 = <f32>3.141592653589793 / <f32>points;
  for (let i: i32 = 0; i < points * 2; i++) {
    const r = (i & 1) == 0 ? rOut : rIn;
    const ang = rot + <f32>i * step;
    const px = cx + Mathf.cos(ang) * r;
    const py = cy + Mathf.sin(ang) * r;
    if (i == 0) pathMoveTo(px, py);
    else pathLineTo(px, py);
  }
  pathClose();
}

export function benchmark(): u64 {
  clearFramebuffer(245, 246, 250, 255);

  // Layer 1: Dark slate rounded backdrop card
  resetEdges();
  addRoundedRect(12.0, 12.0, 232.0, 232.0, 26.0);
  rasterizeSuperSampled(FILL_NONZERO, 24, 32, 52, 245, BLEND_SRC_OVER);

  // Layer 2: Multi-wave cubic Bezier ribbons
  resetEdges();
  pathMoveTo(18.0, 130.0);
  pathCubicTo(70.0, 30.0, 180.0, 210.0, 238.0, 95.0);
  pathLineTo(238.0, 165.0);
  pathCubicTo(175.0, 235.0, 75.0, 85.0, 18.0, 180.0);
  pathClose();
  rasterizeSuperSampled(FILL_NONZERO, 42, 165, 245, 210, BLEND_SRC_OVER);

  // Layer 3: Concentric EvenOdd torus + overlapping Multiply circle
  resetEdges();
  addCircle(110.0, 118.0, 68.0, true);
  addCircle(110.0, 118.0, 42.0, true);
  addCircle(110.0, 118.0, 22.0, false);
  rasterizeSuperSampled(FILL_EVENODD, 250, 110, 75, 220, BLEND_SRC_OVER);

  resetEdges();
  addCircle(156.0, 134.0, 56.0, true);
  rasterizeSuperSampled(FILL_NONZERO, 120, 220, 140, 190, BLEND_MULTIPLY);

  // Layer 4: Overlapping self-intersecting 9-point & 7-point stars (EvenOdd vs NonZero)
  resetEdges();
  addStar(132.0, 128.0, 78.0, 30.0, 9, 0.25);
  rasterizeSuperSampled(FILL_EVENODD, 255, 215, 70, 200, BLEND_SCREEN);

  resetEdges();
  addStar(82.0, 74.0, 34.0, 14.0, 7, -0.4);
  addStar(184.0, 186.0, 38.0, 16.0, 6, 0.6);
  rasterizeSuperSampled(FILL_NONZERO, 240, 85, 195, 215, BLEND_SRC_OVER);

  let h: u64 = 14695981039346656037;
  const totalBytes = WIDTH * HEIGHT * 4;
  for (let i: i32 = 0; i < totalBytes; i += 4) {
    h ^= <u64>load<u32>(FRAMEBUF + <usize>i);
    h *= 1099511628211;
  }
  return h;
}
