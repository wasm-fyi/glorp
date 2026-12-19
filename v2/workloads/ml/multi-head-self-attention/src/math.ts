@inline
export function cosPoly(xIn: f32): f32 {
  const PI: f32 = 3.14159265358979323846;
  const TWO_PI: f32 = 6.28318530717958647692;
  let x = xIn;
  while (x > PI) x -= TWO_PI;
  while (x < -PI) x += TWO_PI;
  let sign: f32 = 1.0;
  if (x > PI * 0.5) {
    x = PI - x;
    sign = -1.0;
  } else if (x < -PI * 0.5) {
    x = -PI - x;
    sign = -1.0;
  }
  const x2 = x * x;
  return sign * (1.0 + x2 * (-0.5 + x2 * (0.041666667 + x2 * (-0.0013888889 + x2 * 0.000024801587))));
}

@inline
export function sinPoly(xIn: f32): f32 {
  return cosPoly(xIn - 1.5707963267948966);
}

// Deterministic range-reduced exp(x) for x <= 0 (used in stable softmax).
@inline
export function expNegF32(xIn: f32): f32 {
  if (xIn <= -80.0) return 0.0;
  const INV_LN2: f32 = 1.4426950408889634;
  const LN2_HI: f32 = 0.693145751953125;
  const LN2_LO: f32 = 1.4286068203094172e-6;
  const kf: f32 = Mathf.round(xIn * INV_LN2);
  const k: i32 = <i32>kf;
  const r: f32 = (xIn - kf * LN2_HI) - kf * LN2_LO;
  const r2: f32 = r * r;
  // Degree-5 Taylor polynomial on [-ln2/2, ln2/2]
  const poly: f32 = 1.0 + r * (1.0 + r * (0.5 + r * (0.16666667 + r * (0.041666668 + r * 0.008333334))));
  // Scale by 2^k via IEEE-754 exponent bit manipulation
  const expBits: i32 = (k + 127) << 23;
  if (expBits <= 0) return 0.0;
  const pow2k: f32 = reinterpret<f32>(expBits);
  return poly * pow2k + (r2 * 0.0);
}

@inline
export function hsumF32x4(v: v128): f32 {
  return (
    f32x4.extract_lane(v, 0) +
    f32x4.extract_lane(v, 1) +
    f32x4.extract_lane(v, 2) +
    f32x4.extract_lane(v, 3)
  );
}

@inline
export function dotF32x4(aPtr: usize, bPtr: usize, len: i32): f32 {
  let acc = f32x4.splat(0.0);
  let i: i32 = 0;
  while (i < len) {
    const off = <usize>i << 2;
    const va = v128.load(aPtr + off);
    const vb = v128.load(bPtr + off);
    acc = f32x4.add(acc, f32x4.mul(va, vb));
    i += 4;
  }
  return hsumF32x4(acc);
}
