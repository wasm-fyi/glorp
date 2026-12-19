// W3C CSS Compositing & Blending Level 1 non-separable HSL helpers
// Fixed-point Q15 representation: 0 -> 0, 1.0 -> 32768 (ONE)

export const ONE: i32 = 32768;
export const HALF: i32 = 16384;

// Scratch 3 x i32 output slot for (r, g, b) in static linear memory
export const HSL_OUT_PTR: usize = memory.data(16);

@inline
export function clampQ15(v: i32): i32 {
  if (v < 0) return 0;
  if (v > ONE) return ONE;
  return v;
}

@inline
export function min3(a: i32, b: i32, c: i32): i32 {
  let m = a < b ? a : b;
  return m < c ? m : c;
}

@inline
export function max3(a: i32, b: i32, c: i32): i32 {
  let m = a > b ? a : b;
  return m > c ? m : c;
}

// Lum(C) = 0.3 * R + 0.59 * G + 0.11 * B
// 9830 + 19333 + 3605 == 32768 (exact Q15 unity)
@inline
export function lumQ15(r: i32, g: i32, b: i32): i32 {
  return (9830 * r + 19333 * g + 3605 * b + HALF) >> 15;
}

@inline
export function satQ15(r: i32, g: i32, b: i32): i32 {
  return max3(r, g, b) - min3(r, g, b);
}

// ClipColor(C) per W3C spec:
// If any channel < 0, scale toward luminance l until min == 0.
// If any channel > ONE, scale toward luminance l until max == ONE.
export function clipColorQ15(r: i32, g: i32, b: i32): void {
  const l = lumQ15(r, g, b);
  const n = min3(r, g, b);
  const x = max3(r, g, b);

  let rr = r;
  let gg = g;
  let bb = b;

  if (n < 0) {
    const denom = l - n;
    if (denom > 0) {
      rr = l + <i32>((<i64>(rr - l) * <i64>l) / <i64>denom);
      gg = l + <i32>((<i64>(gg - l) * <i64>l) / <i64>denom);
      bb = l + <i32>((<i64>(bb - l) * <i64>l) / <i64>denom);
    } else {
      rr = l;
      gg = l;
      bb = l;
    }
  }

  if (x > ONE) {
    const denom = x - l;
    if (denom > 0) {
      const span = ONE - l;
      rr = l + <i32>((<i64>(rr - l) * <i64>span) / <i64>denom);
      gg = l + <i32>((<i64>(gg - l) * <i64>span) / <i64>denom);
      bb = l + <i32>((<i64>(bb - l) * <i64>span) / <i64>denom);
    } else {
      rr = l;
      gg = l;
      bb = l;
    }
  }

  store<i32>(HSL_OUT_PTR, clampQ15(rr), 0);
  store<i32>(HSL_OUT_PTR, clampQ15(gg), 4);
  store<i32>(HSL_OUT_PTR, clampQ15(bb), 8);
}

// SetLum(C, l): d = l - Lum(C), C += d, ClipColor(C)
export function setLumQ15(r: i32, g: i32, b: i32, l: i32): void {
  const d = l - lumQ15(r, g, b);
  clipColorQ15(r + d, g + d, b + d);
}

@inline
function setSatOrdered(cmin: i32, cmid: i32, cmax: i32, s: i32): void {
  if (cmax > cmin) {
    const mid = <i32>((<i64>(cmid - cmin) * <i64>s) / <i64>(cmax - cmin));
    store<i32>(HSL_OUT_PTR, 0, 0);
    store<i32>(HSL_OUT_PTR, mid, 4);
    store<i32>(HSL_OUT_PTR, s, 8);
  } else {
    store<i32>(HSL_OUT_PTR, 0, 0);
    store<i32>(HSL_OUT_PTR, 0, 4);
    store<i32>(HSL_OUT_PTR, 0, 8);
  }
}

// SetSat(C, s) per W3C spec (preserving channel ordering)
export function setSatQ15(r: i32, g: i32, b: i32, s: i32): void {
  // Sort indices 0=R, 1=G, 2=B into min, mid, max
  if (r <= g) {
    if (g <= b) {
      // r <= g <= b
      setSatOrdered(r, g, b, s);
      // out: [min, mid, max] -> [r, g, b] (already in order)
    } else if (r <= b) {
      // r <= b < g
      setSatOrdered(r, b, g, s);
      const mid = load<i32>(HSL_OUT_PTR, 4);
      const mx = load<i32>(HSL_OUT_PTR, 8);
      store<i32>(HSL_OUT_PTR, mx, 4);
      store<i32>(HSL_OUT_PTR, mid, 8);
    } else {
      // b < r <= g
      setSatOrdered(b, r, g, s);
      const mn = load<i32>(HSL_OUT_PTR, 0);
      const mid = load<i32>(HSL_OUT_PTR, 4);
      const mx = load<i32>(HSL_OUT_PTR, 8);
      store<i32>(HSL_OUT_PTR, mid, 0);
      store<i32>(HSL_OUT_PTR, mx, 4);
      store<i32>(HSL_OUT_PTR, mn, 8);
    }
  } else {
    // g < r
    if (r <= b) {
      // g < r <= b
      setSatOrdered(g, r, b, s);
      const mn = load<i32>(HSL_OUT_PTR, 0);
      const mid = load<i32>(HSL_OUT_PTR, 4);
      store<i32>(HSL_OUT_PTR, mid, 0);
      store<i32>(HSL_OUT_PTR, mn, 4);
    } else if (g <= b) {
      // g <= b < r
      setSatOrdered(g, b, r, s);
      const mn = load<i32>(HSL_OUT_PTR, 0);
      const mid = load<i32>(HSL_OUT_PTR, 4);
      const mx = load<i32>(HSL_OUT_PTR, 8);
      store<i32>(HSL_OUT_PTR, mx, 0);
      store<i32>(HSL_OUT_PTR, mn, 4);
      store<i32>(HSL_OUT_PTR, mid, 8);
    } else {
      // b < g < r
      setSatOrdered(b, g, r, s);
      const mn = load<i32>(HSL_OUT_PTR, 0);
      const mx = load<i32>(HSL_OUT_PTR, 8);
      store<i32>(HSL_OUT_PTR, mx, 0);
      store<i32>(HSL_OUT_PTR, mn, 8);
    }
  }
}

// B(Cb, Cs) for Hue: SetLum(SetSat(Cs, Sat(Cb)), Lum(Cb))
export function blendHue(br: i32, bg: i32, bb: i32, sr: i32, sg: i32, sb: i32): void {
  const sb_val = satQ15(br, bg, bb);
  const lb_val = lumQ15(br, bg, bb);
  setSatQ15(sr, sg, sb, sb_val);
  setLumQ15(
    load<i32>(HSL_OUT_PTR, 0),
    load<i32>(HSL_OUT_PTR, 4),
    load<i32>(HSL_OUT_PTR, 8),
    lb_val
  );
}

// B(Cb, Cs) for Saturation: SetLum(SetSat(Cb, Sat(Cs)), Lum(Cb))
export function blendSaturation(br: i32, bg: i32, bb: i32, sr: i32, sg: i32, sb: i32): void {
  const ss_val = satQ15(sr, sg, sb);
  const lb_val = lumQ15(br, bg, bb);
  setSatQ15(br, bg, bb, ss_val);
  setLumQ15(
    load<i32>(HSL_OUT_PTR, 0),
    load<i32>(HSL_OUT_PTR, 4),
    load<i32>(HSL_OUT_PTR, 8),
    lb_val
  );
}

// B(Cb, Cs) for Color: SetLum(Cs, Lum(Cb))
export function blendColor(br: i32, bg: i32, bb: i32, sr: i32, sg: i32, sb: i32): void {
  setLumQ15(sr, sg, sb, lumQ15(br, bg, bb));
}

// B(Cb, Cs) for Luminosity: SetLum(Cb, Lum(Cs))
export function blendLuminosity(br: i32, bg: i32, bb: i32, sr: i32, sg: i32, sb: i32): void {
  setLumQ15(br, bg, bb, lumQ15(sr, sg, sb));
}
