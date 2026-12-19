export const PI: f32 = 3.1415926535897932;

@inline
export function clampf(v: f32, lo: f32, hi: f32): f32 {
  return Mathf.min(Mathf.max(v, lo), hi);
}

@inline
export function lerpf(a: f32, b: f32, t: f32): f32 {
  return a + (b - a) * t;
}

// Returns distance to nearest positive intersection of ray (o, d) with sphere of radius R centered at origin,
// or -1.0 if no forward intersection exists.
@inline
export function raySphereIntersectNearest(
  ox: f32, oy: f32, oz: f32,
  dx: f32, dy: f32, dz: f32,
  radius: f32
): f32 {
  const b: f32 = ox * dx + oy * dy + oz * dz;
  const c: f32 = ox * ox + oy * oy + oz * oz - radius * radius;
  const disc: f32 = b * b - c;
  if (disc < 0.0) return -1.0;
  const s: f32 = Mathf.sqrt(disc);
  const t0: f32 = -b - s;
  const t1: f32 = -b + s;
  if (t1 < 0.0) return -1.0;
  if (t0 >= 0.0) return t0;
  return t1;
}

// Distance from (r, mu) along ray to sphere boundary of radius R_bound (r = |p|, mu = dot(p/r, d))
@inline
export function distToSphereBoundary(r: f32, mu: f32, radius: f32): f32 {
  const disc: f32 = r * r * (mu * mu - <f32>1.0) + radius * radius;
  return Mathf.max(<f32>0.0, -r * mu + Mathf.sqrt(Mathf.max(<f32>0.0, disc)));
}

@inline
export function rayleighPhase(cosTheta: f32): f32 {
  return (<f32>3.0 / (<f32>16.0 * PI)) * (<f32>1.0 + cosTheta * cosTheta);
}

@inline
export function miePhaseHG(cosTheta: f32, g: f32): f32 {
  const g2: f32 = g * g;
  const denom: f32 = <f32>1.0 + g2 - <f32>2.0 * g * cosTheta;
  return (<f32>3.0 / (<f32>8.0 * PI)) * ((<f32>1.0 - g2) * (<f32>1.0 + cosTheta * cosTheta)) /
    ((<f32>2.0 + g2) * denom * Mathf.sqrt(Mathf.max(denom, <f32>1e-5)));
}

// Bilinear RGBA32F sampler (clamped UV in [0, 1])
export function sampleLUT2D(
  buf: usize, w: i32, h: i32,
  uIn: f32, vIn: f32,
  outRGBA: usize
): void {
  const u: f32 = clampf(uIn, <f32>0.0, <f32>1.0) * <f32>(w - 1);
  const v: f32 = clampf(vIn, <f32>0.0, <f32>1.0) * <f32>(h - 1);
  const x0: i32 = <i32>Mathf.floor(u);
  const y0: i32 = <i32>Mathf.floor(v);
  const x1: i32 = x0 + 1 < w ? x0 + 1 : x0;
  const y1: i32 = y0 + 1 < h ? y0 + 1 : y0;
  const fx: f32 = u - <f32>x0;
  const fy: f32 = v - <f32>y0;

  const p00: usize = buf + (<usize>(y0 * w + x0) << 4);
  const p10: usize = buf + (<usize>(y0 * w + x1) << 4);
  const p01: usize = buf + (<usize>(y1 * w + x0) << 4);
  const p11: usize = buf + (<usize>(y1 * w + x1) << 4);

  const c00: v128 = v128.load(p00);
  const c10: v128 = v128.load(p10);
  const c01: v128 = v128.load(p01);
  const c11: v128 = v128.load(p11);

  const vfx = f32x4.splat(fx);
  const vfy = f32x4.splat(fy);
  const top = f32x4.add(c00, f32x4.mul(f32x4.sub(c10, c00), vfx));
  const bot = f32x4.add(c01, f32x4.mul(f32x4.sub(c11, c01), vfx));
  const res = f32x4.add(top, f32x4.mul(f32x4.sub(bot, top), vfy));
  v128.store(outRGBA, res);
}

// SIMD128 ACES Filmic Tonemapping + Gamma 2.2 approximation + RGBA8 quantization
@inline
export function tonemapACES_SIMD(hdrRGB: v128, exposure: f32): u32 {
  let c = f32x4.mul(hdrRGB, f32x4.splat(exposure));
  // ACES Narkowicz fit: (c*(2.51*c + 0.03)) / (c*(2.43*c + 0.59) + 0.14)
  const num = f32x4.mul(c, f32x4.add(f32x4.mul(c, f32x4.splat(2.51)), f32x4.splat(0.03)));
  const den = f32x4.add(f32x4.mul(c, f32x4.add(f32x4.mul(c, f32x4.splat(2.43)), f32x4.splat(0.59))), f32x4.splat(0.14));
  c = f32x4.div(num, den);
  c = f32x4.min(f32x4.max(c, f32x4.splat(0.0)), f32x4.splat(1.0));
  // Fast gamma ~2.0 (sqrt) + sRGB scale to [0, 255]
  const srgb = f32x4.mul(f32x4.sqrt(c), f32x4.splat(255.0));
  const q = i32x4.trunc_sat_f32x4_s(srgb);
  const r: u32 = <u32>i32x4.extract_lane(q, 0) & 0xFF;
  const g: u32 = <u32>i32x4.extract_lane(q, 1) & 0xFF;
  const b: u32 = <u32>i32x4.extract_lane(q, 2) & 0xFF;
  return r | (g << 8) | (b << 16) | 0xFF000000;
}
