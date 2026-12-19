// Relaxed-SIMD bore acoustic energy analyzer & 2nd-order flared bell radiation filter.

export class BellFilter {
  // 2nd-order lowpass reflection filter H_R(z) + complementary highpass radiation
  x1: f32 = 0.0;
  x2: f32 = 0.0;
  y1: f32 = 0.0;
  y2: f32 = 0.0;
  b0: f32 = 0.0;
  b1: f32 = 0.0;
  b2: f32 = 0.0;
  a1: f32 = 0.0;
  a2: f32 = 0.0;
}

export function bellConfigure(bf: BellFilter, cutoffHz: f32, sampleRate: f32): void {
  bf.x1 = 0.0;
  bf.x2 = 0.0;
  bf.y1 = 0.0;
  bf.y2 = 0.0;

  // Biquad low-pass reflection filter representing flared horn bell impedance cutoff
  const w0 = <f32>6.28318530718 * (cutoffHz / sampleRate);
  const cosW = Mathf.cos(w0);
  const alpha = Mathf.sin(w0) / (<f32>2.0 * <f32>0.70710678);
  const a0 = <f32>1.0 + alpha;
  const invA0 = <f32>1.0 / a0;

  // Inverted polarity (-1) for open-bell pressure reflection below cutoff
  const scale = <f32>-0.92 * invA0;
  bf.b0 = ((<f32>1.0 - cosW) * <f32>0.5) * scale;
  bf.b1 = (<f32>1.0 - cosW) * scale;
  bf.b2 = bf.b0;
  bf.a1 = (<f32>-2.0 * cosW) * invA0;
  bf.a2 = (<f32>1.0 - alpha) * invA0;
}

/**
 * Steps the flared-bell acoustic boundary:
 *   - Reflects low-frequency energy back into the bore (returned as pBack)
 *   - Radiates high-frequency energy out into free space (returned via outRad)
 */
@inline
export function bellReflectAndRadiate(bf: BellFilter, pFwdBell: f32): u64 {
  const refl =
    bf.b0 * pFwdBell +
    bf.b1 * bf.x1 +
    bf.b2 * bf.x2 -
    bf.a1 * bf.y1 -
    bf.a2 * bf.y2;

  bf.x2 = bf.x1;
  bf.x1 = pFwdBell;
  bf.y2 = bf.y1;
  bf.y1 = refl;

  // Radiated acoustic pressure at bell mouth = p_fwd + p_refl
  const rad = pFwdBell + refl;
  return (<u64>reinterpret<u32>(refl)) | ((<u64>reinterpret<u32>(rad)) << 32);
}

/**
 * Builds flared brass bore cross-section profile (cylindrical mouthpiece + conical leadpipe
 * + exponential Bessel horn bell flare) and computes Kelly-Lochbaum reflection coeffs.
 */
export function buildFlaredBoreProfile(
  reflPtr: usize,
  z0Ptr: usize,
  segs: i32,
  bellFlare: f32,
  throatRadius: f32
): void {
  const sPtr = memory.data(64 * 4);
  for (let j: i32 = 0; j < segs; j++) {
    const u = <f32>j / <f32>(segs - 1);
    let r: f32 = throatRadius;
    if (u < <f32>0.35) {
      // Cylindrical tuning slide + valve section
      r = throatRadius * (<f32>1.0 + <f32>0.06 * u);
    } else {
      // Exponential flared bell section
      const t = (u - <f32>0.35) / <f32>0.65;
      r = throatRadius * (<f32>1.02 + bellFlare * Mathf.exp(<f32>2.8 * (t - <f32>1.0)) * t * t);
    }
    const area = <f32>3.14159265 * r * r;
    store<f32>(sPtr + <usize>(j << 2), area);
    // Acoustic impedance Z_j inversely proportional to cross-sectional area
    store<f32>(z0Ptr + <usize>(j << 2), <f32>1.0 / (area * <f32>1000.0 + <f32>0.05));
  }

  for (let j: i32 = 0; j < segs - 1; j++) {
    const s0 = load<f32>(sPtr + <usize>(j << 2));
    const s1 = load<f32>(sPtr + <usize>((j + 1) << 2));
    const r = (s1 - s0) / (s1 + s0);
    store<f32>(reflPtr + <usize>(j << 2), r);
  }
  store<f32>(reflPtr + <usize>((segs - 1) << 2), <f32>0.0);
}

/**
 * Vectorized traveling-wave pressure energy + peak clamp using Wasm 3.0
 * relaxed-SIMD (`f32x4.relaxed_madd`, `f32x4.relaxed_min`, `f32x4.relaxed_max`).
 */
export function simdBoreWaveEnergy(pfPtr: usize, pbPtr: usize, segs: i32): f32 {
  let acc = f32x4.splat(0.0);
  const vlo = f32x4.splat(-2.0);
  const vhi = f32x4.splat(2.0);
  let i: i32 = 0;
  while (i + 4 <= segs) {
    const off = <usize>(i << 2);
    const vf = f32x4.relaxed_min(f32x4.relaxed_max(v128.load(pfPtr + off), vlo), vhi);
    const vb = f32x4.relaxed_min(f32x4.relaxed_max(v128.load(pbPtr + off), vlo), vhi);
    acc = f32x4.relaxed_madd(vf, vf, acc);
    acc = f32x4.relaxed_madd(vb, vb, acc);
    i += 4;
  }
  let sum =
    f32x4.extract_lane(acc, 0) +
    f32x4.extract_lane(acc, 1) +
    f32x4.extract_lane(acc, 2) +
    f32x4.extract_lane(acc, 3);
  while (i < segs) {
    const f = load<f32>(pfPtr + <usize>(i << 2));
    const b = load<f32>(pbPtr + <usize>(i << 2));
    sum += f * f + b * b;
    i++;
  }
  return sum;
}
