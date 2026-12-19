import {
  ONE,
  HALF,
  HSL_OUT_PTR,
  clampQ15,
  blendHue,
  blendSaturation,
  blendColor,
  blendLuminosity
} from "./hsl";

export const MODE_NORMAL: i32 = 0;
export const MODE_MULTIPLY: i32 = 1;
export const MODE_SCREEN: i32 = 2;
export const MODE_OVERLAY: i32 = 3;
export const MODE_DARKEN: i32 = 4;
export const MODE_LIGHTEN: i32 = 5;
export const MODE_COLOR_DODGE: i32 = 6;
export const MODE_COLOR_BURN: i32 = 7;
export const MODE_HARD_LIGHT: i32 = 8;
export const MODE_SOFT_LIGHT: i32 = 9;
export const MODE_DIFFERENCE: i32 = 10;
export const MODE_EXCLUSION: i32 = 11;
export const MODE_HUE: i32 = 12;
export const MODE_SATURATION: i32 = 13;
export const MODE_COLOR: i32 = 14;
export const MODE_LUMINOSITY: i32 = 15;

@inline
export function u8ToQ15(v: i32): i32 {
  // Exact mapping: 0 -> 0, 255 -> 32768
  return (v * ONE + 127) / 255;
}

@inline
export function q15ToU8(v: i32): u8 {
  const c = clampQ15(v);
  return <u8>((c * 255 + HALF) >> 15);
}

@inline
export function mulQ15(a: i32, b: i32): i32 {
  return (a * b + HALF) >> 15;
}

// Integer square root for Q15 SoftLight: returns sqrt(x * ONE) in Q15
function sqrtQ15(x: i32): i32 {
  if (x <= 0) return 0;
  const scaled: i64 = <i64>x << 15;
  let g: i64 = <i64>x + HALF;
  for (let i: i32 = 0; i < 8; i++) {
    if (g <= 0) return 0;
    g = (g + scaled / g) >> 1;
  }
  return <i32>g;
}

@inline
function hardLightChannel(cb: i32, cs: i32): i32 {
  if (cs <= HALF) {
    return mulQ15(cb, cs << 1);
  }
  const twoCsMinus1 = (cs << 1) - ONE;
  return cb + twoCsMinus1 - mulQ15(cb, twoCsMinus1);
}

@inline
function softLightChannel(cb: i32, cs: i32): i32 {
  if (cs <= HALF) {
    const d = cb - mulQ15(ONE - (cs << 1), mulQ15(cb, ONE - cb));
    return clampQ15(d);
  }
  let d_cb: i32;
  if (cb <= (ONE >> 2)) {
    // ((16 * cb - 12) * cb + 4) * cb
    const cb2 = mulQ15(cb, cb);
    const term = 16 * cb2 - 12 * cb + 4 * ONE;
    d_cb = mulQ15(term, cb);
  } else {
    d_cb = sqrtQ15(cb);
  }
  return clampQ15(cb + mulQ15((cs << 1) - ONE, d_cb - cb));
}

export function blendSeparableChannel(mode: i32, cb: i32, cs: i32): i32 {
  if (mode == MODE_NORMAL) return cs;
  if (mode == MODE_MULTIPLY) return mulQ15(cb, cs);
  if (mode == MODE_SCREEN) return cb + cs - mulQ15(cb, cs);
  if (mode == MODE_OVERLAY) return hardLightChannel(cs, cb);
  if (mode == MODE_DARKEN) return cb < cs ? cb : cs;
  if (mode == MODE_LIGHTEN) return cb > cs ? cb : cs;
  if (mode == MODE_COLOR_DODGE) {
    if (cb <= 0) return 0;
    if (cs >= ONE) return ONE;
    const res = (cb * ONE) / (ONE - cs);
    return res > ONE ? ONE : res;
  }
  if (mode == MODE_COLOR_BURN) {
    if (cb >= ONE) return ONE;
    if (cs <= 0) return 0;
    const sub = ((ONE - cb) * ONE) / cs;
    return sub >= ONE ? 0 : ONE - sub;
  }
  if (mode == MODE_HARD_LIGHT) return hardLightChannel(cb, cs);
  if (mode == MODE_SOFT_LIGHT) return softLightChannel(cb, cs);
  if (mode == MODE_DIFFERENCE) {
    const d = cb - cs;
    return d < 0 ? -d : d;
  }
  // MODE_EXCLUSION
  return cb + cs - (mulQ15(cb, cs) << 1);
}

// Composite an entire RGBA8 span of length `len` onto `dstPtr` using `srcPtr` (straight RGBA8)
// according to W3C Compositing and Blending Level 1:
//   ao = as + ab * (1 - as)
//   Cs_blend = (1 - ab) * Cs + ab * B(Cb, Cs)
//   Co = (as * Cs_blend + ab * (1 - as) * Cb) / ao
export function compositeSpan(
  dstPtr: usize,
  srcPtr: usize,
  len: i32,
  mode: i32,
  shapeOpacityQ15: i32
): void {
  for (let i: i32 = 0; i < len; i++) {
    const off: usize = <usize>(i << 2);
    const sa_raw = u8ToQ15(<i32>load<u8>(srcPtr + off + 3));
    const sa = mulQ15(sa_raw, shapeOpacityQ15);
    if (sa <= 0) continue;

    const sr = u8ToQ15(<i32>load<u8>(srcPtr + off));
    const sg = u8ToQ15(<i32>load<u8>(srcPtr + off + 1));
    const sb = u8ToQ15(<i32>load<u8>(srcPtr + off + 2));

    const ba = u8ToQ15(<i32>load<u8>(dstPtr + off + 3));
    if (ba <= 0) {
      store<u8>(dstPtr + off, q15ToU8(sr));
      store<u8>(dstPtr + off + 1, q15ToU8(sg));
      store<u8>(dstPtr + off + 2, q15ToU8(sb));
      store<u8>(dstPtr + off + 3, q15ToU8(sa));
      continue;
    }

    const br = u8ToQ15(<i32>load<u8>(dstPtr + off));
    const bg = u8ToQ15(<i32>load<u8>(dstPtr + off + 1));
    const bb = u8ToQ15(<i32>load<u8>(dstPtr + off + 2));

    let mr: i32;
    let mg: i32;
    let mb: i32;

    if (mode >= MODE_HUE) {
      if (mode == MODE_HUE) {
        blendHue(br, bg, bb, sr, sg, sb);
      } else if (mode == MODE_SATURATION) {
        blendSaturation(br, bg, bb, sr, sg, sb);
      } else if (mode == MODE_COLOR) {
        blendColor(br, bg, bb, sr, sg, sb);
      } else {
        blendLuminosity(br, bg, bb, sr, sg, sb);
      }
      mr = load<i32>(HSL_OUT_PTR, 0);
      mg = load<i32>(HSL_OUT_PTR, 4);
      mb = load<i32>(HSL_OUT_PTR, 8);
    } else {
      mr = blendSeparableChannel(mode, br, sr);
      mg = blendSeparableChannel(mode, bg, sg);
      mb = blendSeparableChannel(mode, bb, sb);
    }

    const invBa = ONE - ba;
    const invSa = ONE - sa;
    const oa = sa + mulQ15(ba, invSa);

    if (oa <= 0) {
      store<u32>(dstPtr + off, 0);
      continue;
    }

    const cbr = mulQ15(invBa, sr) + mulQ15(ba, mr);
    const cbg = mulQ15(invBa, sg) + mulQ15(ba, mg);
    const cbb = mulQ15(invBa, sb) + mulQ15(ba, mb);

    const w_b = mulQ15(ba, invSa);
    const pr = sa * cbr + w_b * br;
    const pg = sa * cbg + w_b * bg;
    const pb = sa * cbb + w_b * bb;

    const outR = clampQ15(<i32>(pr / oa));
    const outG = clampQ15(<i32>(pg / oa));
    const outB = clampQ15(<i32>(pb / oa));

    store<u8>(dstPtr + off, q15ToU8(outR));
    store<u8>(dstPtr + off + 1, q15ToU8(outG));
    store<u8>(dstPtr + off + 2, q15ToU8(outB));
    store<u8>(dstPtr + off + 3, q15ToU8(oa));
  }
}
