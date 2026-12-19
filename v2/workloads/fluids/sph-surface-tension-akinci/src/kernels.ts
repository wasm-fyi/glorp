export const PI_F32: f32 = 3.141592653589793;

// Monaghan 3D Cubic Spline kernel W(r, h)
@inline
export function cubicSplineW(r: f32, invH: f32, sigma3d: f32): f32 {
  const q = r * invH;
  if (q >= 1.0) return 0.0;
  if (q <= 0.5) {
    const q2 = q * q;
    return sigma3d * (1.0 - 6.0 * q2 + 6.0 * q2 * q);
  }
  const t: f32 = <f32>1.0 - q;
  return sigma3d * <f32>2.0 * t * t * t;
}

// Radial derivative factor (1/r) * dW/dr for gradW = diff * factor
@inline
export function cubicSplineGradFactor(r: f32, invH: f32, gradNorm: f32): f32 {
  const q = r * invH;
  if (q >= 1.0 || r <= 1.0e-7) return 0.0;
  if (q <= 0.5) {
    return gradNorm * q * (3.0 * q - 2.0) / r;
  }
  const t: f32 = <f32>1.0 - q;
  return -gradNorm * t * t / r;
}

// Akinci (2013) symmetric spline cohesion kernel C(r, h)
// C(r) = (32 / (pi * h^9)) * [ 2(h-r)^3 r^3 - h^6/64  if 0 < r <= h/2, (h-r)^3 r^3 if h/2 < r <= h ]
@inline
export function akinciCohesionC(r: f32, h: f32, h6Over64: f32, cohesionNorm: f32): f32 {
  if (r <= 1.0e-7 || r >= h) return 0.0;
  const hr = h - r;
  const hr3 = hr * hr * hr;
  const r3 = r * r * r;
  const prod = hr3 * r3;
  if (r <= 0.5 * h) {
    return cohesionNorm * (2.0 * prod - h6Over64);
  }
  return cohesionNorm * prod;
}

// SIMD128 f32x4 symplectic Euler velocity + position step over SoA buffers (padded to multiple of 4)
export function integrateSimdF32(
  posPtr: usize,
  velPtr: usize,
  accPtr: usize,
  count: i32,
  dt: f32
): void {
  const dtV = f32x4.splat(dt);
  let i: i32 = 0;
  const vecEnd = count & ~3;
  for (; i < vecEnd; i += 4) {
    const off = <usize>(i << 2);
    const v = v128.load(velPtr + off);
    const a = v128.load(accPtr + off);
    const p = v128.load(posPtr + off);
    const vNew = f32x4.add(v, f32x4.mul(a, dtV));
    const pNew = f32x4.add(p, f32x4.mul(vNew, dtV));
    v128.store(velPtr + off, vNew);
    v128.store(posPtr + off, pNew);
  }
  for (; i < count; i++) {
    const off = <usize>(i << 2);
    const v = load<f32>(velPtr + off) + load<f32>(accPtr + off) * dt;
    store<f32>(velPtr + off, v);
    store<f32>(posPtr + off, load<f32>(posPtr + off) + v * dt);
  }
}

// SIMD128 kinetic energy + normal magnitude accumulator
export function sumEnergyAndNormalsSimd(
  velXPtr: usize,
  velYPtr: usize,
  velZPtr: usize,
  normXPtr: usize,
  normYPtr: usize,
  normZPtr: usize,
  count: i32
): f64 {
  let accV = f32x4.splat(0.0);
  let accN = f32x4.splat(0.0);
  let i: i32 = 0;
  const vecEnd = count & ~3;
  for (; i < vecEnd; i += 4) {
    const off = <usize>(i << 2);
    const vx = v128.load(velXPtr + off);
    const vy = v128.load(velYPtr + off);
    const vz = v128.load(velZPtr + off);
    const v2 = f32x4.add(f32x4.mul(vx, vx), f32x4.add(f32x4.mul(vy, vy), f32x4.mul(vz, vz)));
    accV = f32x4.add(accV, v2);

    const nx = v128.load(normXPtr + off);
    const ny = v128.load(normYPtr + off);
    const nz = v128.load(normZPtr + off);
    const n2 = f32x4.add(f32x4.mul(nx, nx), f32x4.add(f32x4.mul(ny, ny), f32x4.mul(nz, nz)));
    accN = f32x4.add(accN, n2);
  }

  let sum: f64 =
    <f64>f32x4.extract_lane(accV, 0) +
    <f64>f32x4.extract_lane(accV, 1) +
    <f64>f32x4.extract_lane(accV, 2) +
    <f64>f32x4.extract_lane(accV, 3) +
    <f64>f32x4.extract_lane(accN, 0) +
    <f64>f32x4.extract_lane(accN, 1) +
    <f64>f32x4.extract_lane(accN, 2) +
    <f64>f32x4.extract_lane(accN, 3);

  for (; i < count; i++) {
    const off = <usize>(i << 2);
    const vx = load<f32>(velXPtr + off);
    const vy = load<f32>(velYPtr + off);
    const vz = load<f32>(velZPtr + off);
    const nx = load<f32>(normXPtr + off);
    const ny = load<f32>(normYPtr + off);
    const nz = load<f32>(normZPtr + off);
    sum += <f64>(vx * vx + vy * vy + vz * vz + nx * nx + ny * ny + nz * nz);
  }
  return sum;
}
