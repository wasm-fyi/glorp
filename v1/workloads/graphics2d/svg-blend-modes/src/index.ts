import { ONE, HALF, HSL_OUT_PTR, lumQ15, satQ15, blendHue, blendSaturation, blendColor, blendLuminosity } from "./hsl";
import {
  MODE_NORMAL,
  MODE_MULTIPLY,
  MODE_SCREEN,
  MODE_OVERLAY,
  MODE_DARKEN,
  MODE_LIGHTEN,
  MODE_COLOR_DODGE,
  MODE_COLOR_BURN,
  MODE_HARD_LIGHT,
  MODE_SOFT_LIGHT,
  MODE_DIFFERENCE,
  MODE_EXCLUSION,
  MODE_HUE,
  MODE_SATURATION,
  MODE_COLOR,
  MODE_LUMINOSITY,
  blendSeparableChannel,
  compositeSpan
} from "./blend";

const WIDTH: i32 = 128;
const HEIGHT: i32 = 128;
const CANVAS_BYTES: usize = <usize>(WIDTH * HEIGHT * 4);
const SPAN_BYTES: usize = <usize>(WIDTH * 4);

const CANVAS_PTR: usize = memory.data(CANVAS_BYTES);
const SPAN_PTR: usize = memory.data(SPAN_BYTES);

function absI32(x: i32): i32 {
  return x < 0 ? -x : x;
}

function verifyKnownAnswers(): bool {
  // 1. Separable identities at 0.5 (HALF)
  if (absI32(blendSeparableChannel(MODE_MULTIPLY, HALF, HALF) - (ONE >> 2)) > 2) return false;
  if (absI32(blendSeparableChannel(MODE_SCREEN, HALF, HALF) - ((ONE * 3) >> 2)) > 2) return false;
  if (blendSeparableChannel(MODE_COLOR_DODGE, HALF, HALF) != ONE) return false;
  if (blendSeparableChannel(MODE_COLOR_BURN, HALF, HALF) != 0) return false;
  if (blendSeparableChannel(MODE_DARKEN, 12000, 24000) != 12000) return false;
  if (blendSeparableChannel(MODE_LIGHTEN, 12000, 24000) != 24000) return false;
  if (blendSeparableChannel(MODE_OVERLAY, HALF, HALF) != HALF) return false;
  if (blendSeparableChannel(MODE_DIFFERENCE, 24000, 10000) != 14000) return false;

  // 2. Non-separable HSL invariants:
  //    Luminosity mode must preserve target luminosity of Cs while adopting Cb hue/sat (unless clipped)
  const br: i32 = 22000;
  const bg: i32 = 9000;
  const bb: i32 = 14000;
  const sr: i32 = 12000;
  const sg: i32 = 20000;
  const sb: i32 = 16000;

  blendLuminosity(br, bg, bb, sr, sg, sb);
  const lr = load<i32>(HSL_OUT_PTR, 0);
  const lg = load<i32>(HSL_OUT_PTR, 4);
  const lb = load<i32>(HSL_OUT_PTR, 8);
  if (absI32(lumQ15(lr, lg, lb) - lumQ15(sr, sg, sb)) > 4) return false;

  blendColor(br, bg, bb, sr, sg, sb);
  const cr = load<i32>(HSL_OUT_PTR, 0);
  const cg = load<i32>(HSL_OUT_PTR, 4);
  const cb = load<i32>(HSL_OUT_PTR, 8);
  if (absI32(lumQ15(cr, cg, cb) - lumQ15(br, bg, bb)) > 4) return false;

  blendSaturation(br, bg, bb, sr, sg, sb);
  const satr = load<i32>(HSL_OUT_PTR, 0);
  const satg = load<i32>(HSL_OUT_PTR, 4);
  const satb = load<i32>(HSL_OUT_PTR, 8);
  if (absI32(satQ15(satr, satg, satb) - satQ15(sr, sg, sb)) > 6) return false;

  blendHue(br, bg, bb, sr, sg, sb);
  const huer = load<i32>(HSL_OUT_PTR, 0);
  const hueg = load<i32>(HSL_OUT_PTR, 4);
  const hueb = load<i32>(HSL_OUT_PTR, 8);
  if (absI32(lumQ15(huer, hueg, hueb) - lumQ15(br, bg, bb)) > 6) return false;

  return true;
}

function fillBackdrop(): void {
  for (let y: i32 = 0; y < HEIGHT; y++) {
    const rowOff: usize = <usize>(y * WIDTH * 4);
    for (let x: i32 = 0; x < WIDTH; x++) {
      const off: usize = rowOff + <usize>(x << 2);
      const r: u8 = <u8>((x * 255) / (WIDTH - 1));
      const g: u8 = <u8>((y * 255) / (HEIGHT - 1));
      const b: u8 = <u8>((((WIDTH - 1 - x) + y) * 255) / (2 * (WIDTH - 1)));
      const a: u8 = <u8>(200 + (((x ^ y) & 7) * 7));
      store<u8>(CANVAS_PTR + off, r);
      store<u8>(CANVAS_PTR + off + 1, g);
      store<u8>(CANVAS_PTR + off + 2, b);
      store<u8>(CANVAS_PTR + off + 3, a);
    }
  }
}

function renderLayer(layerIdx: i32, mode: i32): void {
  const cx: i32 = 24 + ((layerIdx * 31) % 80);
  const cy: i32 = 24 + ((layerIdx * 43) % 80);
  const radius: i32 = 26 + ((layerIdx * 7) % 28);
  const r2: i32 = radius * radius;
  const opacity: i32 = 18000 + ((layerIdx * 3100) % 14000);

  const baseR: i32 = (layerIdx * 67 + 40) & 255;
  const baseG: i32 = (layerIdx * 113 + 95) & 255;
  const baseB: i32 = (layerIdx * 179 + 150) & 255;

  for (let y: i32 = 0; y < HEIGHT; y++) {
    const dy = y - cy;
    const dy2 = dy * dy;
    if (dy2 > r2 && (layerIdx & 1) == 0) continue;

    let any = false;
    for (let x: i32 = 0; x < WIDTH; x++) {
      const off: usize = <usize>(x << 2);
      const dx = x - cx;
      const dist2 = dx * dx + dy2;

      let inside = false;
      if ((layerIdx & 1) == 0) {
        inside = dist2 <= r2;
      } else {
        // Rotated diamond / diagonal ribbon
        inside = absI32(dx + dy) <= radius && absI32(dx - dy) <= (radius + 10);
      }

      if (!inside) {
        store<u32>(SPAN_PTR + off, 0);
        continue;
      }

      any = true;
      const sr: u8 = <u8>((baseR + x * 2 + y) & 255);
      const sg: u8 = <u8>((baseG + y * 3 - x) & 255);
      const sb: u8 = <u8>((baseB + ((dx ^ dy) * 5)) & 255);
      const edgeFade = r2 > 0 ? 255 - ((dist2 * 96) / (r2 + 1)) : 220;
      const sa: u8 = <u8>(edgeFade < 64 ? 64 : (edgeFade > 255 ? 255 : edgeFade));

      store<u8>(SPAN_PTR + off, sr);
      store<u8>(SPAN_PTR + off + 1, sg);
      store<u8>(SPAN_PTR + off + 2, sb);
      store<u8>(SPAN_PTR + off + 3, sa);
    }

    if (any) {
      const rowPtr = CANVAS_PTR + <usize>(y * WIDTH * 4);
      compositeSpan(rowPtr, SPAN_PTR, WIDTH, mode, opacity);
    }
  }
}

export function benchmark(): u64 {
  if (!verifyKnownAnswers()) {
    return 0xDEAD0001;
  }

  fillBackdrop();

  const modes = memory.data<i32>([
    MODE_MULTIPLY,
    MODE_SCREEN,
    MODE_OVERLAY,
    MODE_DARKEN,
    MODE_LIGHTEN,
    MODE_COLOR_DODGE,
    MODE_COLOR_BURN,
    MODE_HARD_LIGHT,
    MODE_SOFT_LIGHT,
    MODE_DIFFERENCE,
    MODE_EXCLUSION,
    MODE_HUE,
    MODE_SATURATION,
    MODE_COLOR,
    MODE_LUMINOSITY,
    MODE_NORMAL
  ]);

  for (let i: i32 = 0; i < 16; i++) {
    const mode = load<i32>(modes + <usize>(i << 2));
    renderLayer(i, mode);
  }

  // FNV-1a 64-bit hash over final composited RGBA8 canvas
  let h: u64 = 14695981039346656037;
  const totalWords: usize = CANVAS_BYTES >> 2;
  for (let i: usize = 0; i < totalWords; i++) {
    const w = load<u32>(CANVAS_PTR + (i << 2));
    h ^= <u64>w;
    h *= 1099511628211;
  }

  return h;
}
