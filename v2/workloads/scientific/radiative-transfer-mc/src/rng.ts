// Deterministic Xoshiro128++ PRNG & SIMD128 f32x4 3D vector / Henyey-Greenstein math

export class Rng {
  s0: u32;
  s1: u32;
  s2: u32;
  s3: u32;

  constructor(seed: u64) {
    let x = seed;
    this.s0 = <u32>Rng.splitMix(x);
    x += 0x9e3779b97f4a7c15;
    this.s1 = <u32>Rng.splitMix(x);
    x += 0x9e3779b97f4a7c15;
    this.s2 = <u32>Rng.splitMix(x);
    x += 0x9e3779b97f4a7c15;
    this.s3 = <u32>Rng.splitMix(x);
    if ((this.s0 | this.s1 | this.s2 | this.s3) == 0) {
      this.s0 = 0x12345678;
    }
  }

  @inline
  static splitMix(zIn: u64): u64 {
    let z = zIn + 0x9e3779b97f4a7c15;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
  }

  @inline
  nextU32(): u32 {
    const res = rotl(this.s0 + this.s3, 7) + this.s0;
    const t = this.s1 << 9;
    this.s2 ^= this.s0;
    this.s3 ^= this.s1;
    this.s1 ^= this.s2;
    this.s0 ^= this.s3;
    this.s2 ^= t;
    this.s3 = rotl(this.s3, 11);
    return res;
  }

  // Uniform float in (0, 1) strictly positive to keep log(u) finite
  @inline
  nextOpen01(): f32 {
    const u = (this.nextU32() >> 8) | 1;
    return <f32>u * 5.960464477539063e-8;
  }

  // Uniform float in [0, 1)
  @inline
  nextF32(): f32 {
    return <f32>(this.nextU32() >> 8) * 5.960464477539063e-8;
  }
}

@inline
export function dot3(a: v128, b: v128): f32 {
  const m = f32x4.mul(a, b);
  return (
    f32x4.extract_lane(m, 0) +
    f32x4.extract_lane(m, 1) +
    f32x4.extract_lane(m, 2)
  );
}

@inline
export function normalize3(v: v128): v128 {
  const d = dot3(v, v);
  const inv: f32 = <f32>1.0 / Mathf.sqrt(Mathf.max(<f32>1e-20, d));
  return f32x4.mul(v, f32x4.splat(inv));
}

// Sample scattering direction using Henyey-Greenstein phase function with anisotropy g in (-1, 1)
// Returns normalized direction vector [dx, dy, dz, 0] in f32x4 SIMD128.
export function sampleHenyeyGreenstein(dir: v128, g: f32, rng: Rng): v128 {
  const xi1 = rng.nextOpen01();
  let cosTheta: f32;

  if (Mathf.abs(g) < <f32>1e-4) {
    cosTheta = <f32>2.0 * xi1 - <f32>1.0;
  } else {
    const g2: f32 = g * g;
    const sqrTerm: f32 = (<f32>1.0 - g2) / (<f32>1.0 - g + <f32>2.0 * g * xi1);
    cosTheta = (<f32>1.0 + g2 - sqrTerm * sqrTerm) / (<f32>2.0 * g);
    if (cosTheta > <f32>1.0) cosTheta = <f32>1.0;
    if (cosTheta < <f32>-1.0) cosTheta = <f32>-1.0;
  }

  const sinTheta: f32 = Mathf.sqrt(Mathf.max(<f32>0.0, <f32>1.0 - cosTheta * cosTheta));
  const phi: f32 = <f32>6.283185307179586 * rng.nextF32();
  const cosPhi: f32 = Mathf.cos(phi);
  const sinPhi: f32 = Mathf.sin(phi);

  const ux: f32 = f32x4.extract_lane(dir, 0);
  const uy: f32 = f32x4.extract_lane(dir, 1);
  const uz: f32 = f32x4.extract_lane(dir, 2);

  // Build orthonormal tangent frame (t1, t2, dir) without pole singularity
  let t1: v128;
  let t2: v128;
  if (Mathf.abs(uz) > <f32>0.9999) {
    t1 = f32x4(1.0, 0.0, 0.0, 0.0);
    t2 = f32x4(0.0, uz >= <f32>0.0 ? 1.0 : -1.0, 0.0, 0.0);
  } else {
    const oneMinusUz2: f32 = <f32>1.0 - uz * uz;
    const invDenom: f32 = <f32>1.0 / Mathf.sqrt(oneMinusUz2);
    t1 = f32x4(-uy * invDenom, ux * invDenom, 0.0, 0.0);
    t2 = f32x4(-ux * uz * invDenom, -uy * uz * invDenom, oneMinusUz2 * invDenom, 0.0);
  }

  const c1 = f32x4.splat(sinTheta * cosPhi);
  const c2 = f32x4.splat(sinTheta * sinPhi);
  const c3 = f32x4.splat(cosTheta);

  const nextDir = f32x4.add(
    f32x4.add(f32x4.mul(t1, c1), f32x4.mul(t2, c2)),
    f32x4.mul(dir, c3)
  );
  return normalize3(nextDir);
}
