// 3D linear algebra helpers operating on flat f64 memory slots (zero heap allocation).

export const EPSILON: f64 = 1e-12;

export class Vec3 {
  x: f64;
  y: f64;
  z: f64;

  constructor(x: f64 = 0.0, y: f64 = 0.0, z: f64 = 0.0) {
    this.x = x;
    this.y = y;
    this.z = z;
  }
}

@inline
export function v3Dot(ax: f64, ay: f64, az: f64, bx: f64, by: f64, bz: f64): f64 {
  return ax * bx + ay * by + az * bz;
}

@inline
export function v3LenSq(x: f64, y: f64, z: f64): f64 {
  return x * x + y * y + z * z;
}

@inline
export function v3Len(x: f64, y: f64, z: f64): f64 {
  return Math.sqrt(x * x + y * y + z * z);
}

@inline
export function clampF64(x: f64, lo: f64, hi: f64): f64 {
  if (x < lo) return lo;
  if (x > hi) return hi;
  return x;
}

@inline
export function absF64(x: f64): f64 {
  return x < 0.0 ? -x : x;
}

@inline
export function maxF64(a: f64, b: f64): f64 {
  return a > b ? a : b;
}

@inline
export function minF64(a: f64, b: f64): f64 {
  return a < b ? a : b;
}

// Writes a 3x3 rotation matrix (row-major, 9 f64s) from unit quaternion (qx, qy, qz, qw).
export function mat3FromQuat(outPtr: usize, qx: f64, qy: f64, qz: f64, qw: f64): void {
  const n = Math.sqrt(qx * qx + qy * qy + qz * qz + qw * qw);
  const inv = n > EPSILON ? 1.0 / n : 1.0;
  const x = qx * inv;
  const y = qy * inv;
  const z = qz * inv;
  const w = qw * inv;

  const xx = x * x;
  const yy = y * y;
  const zz = z * z;
  const xy = x * y;
  const xz = x * z;
  const yz = y * z;
  const wx = w * x;
  const wy = w * y;
  const wz = w * z;

  store<f64>(outPtr + 0, 1.0 - 2.0 * (yy + zz));
  store<f64>(outPtr + 8, 2.0 * (xy - wz));
  store<f64>(outPtr + 16, 2.0 * (xz + wy));

  store<f64>(outPtr + 24, 2.0 * (xy + wz));
  store<f64>(outPtr + 32, 1.0 - 2.0 * (xx + zz));
  store<f64>(outPtr + 40, 2.0 * (yz - wx));

  store<f64>(outPtr + 48, 2.0 * (xz - wy));
  store<f64>(outPtr + 56, 2.0 * (yz + wx));
  store<f64>(outPtr + 64, 1.0 - 2.0 * (xx + yy));
}

// Builds a rotation matrix from axis-angle (ux, uy, uz, angleRad).
export function mat3FromAxisAngle(
  outPtr: usize,
  ux: f64,
  uy: f64,
  uz: f64,
  angle: f64
): void {
  const l = v3Len(ux, uy, uz);
  const inv = l > EPSILON ? 1.0 / l : 0.0;
  const half = 0.5 * angle;
  const s = Math.sin(half);
  const c = Math.cos(half);
  mat3FromQuat(outPtr, ux * inv * s, uy * inv * s, uz * inv * s, c);
}

// Multiplies M * v and writes to outPtr (3 f64s).
@inline
export function mat3MulVec(matPtr: usize, vx: f64, vy: f64, vz: f64, outPtr: usize): void {
  const m00 = load<f64>(matPtr + 0);
  const m01 = load<f64>(matPtr + 8);
  const m02 = load<f64>(matPtr + 16);
  const m10 = load<f64>(matPtr + 24);
  const m11 = load<f64>(matPtr + 32);
  const m12 = load<f64>(matPtr + 40);
  const m20 = load<f64>(matPtr + 48);
  const m21 = load<f64>(matPtr + 56);
  const m22 = load<f64>(matPtr + 64);

  store<f64>(outPtr + 0, m00 * vx + m01 * vy + m02 * vz);
  store<f64>(outPtr + 8, m10 * vx + m11 * vy + m12 * vz);
  store<f64>(outPtr + 16, m20 * vx + m21 * vy + m22 * vz);
}

// Multiplies M^T * v and writes to outPtr (3 f64s).
@inline
export function mat3TMulVec(matPtr: usize, vx: f64, vy: f64, vz: f64, outPtr: usize): void {
  const m00 = load<f64>(matPtr + 0);
  const m01 = load<f64>(matPtr + 8);
  const m02 = load<f64>(matPtr + 16);
  const m10 = load<f64>(matPtr + 24);
  const m11 = load<f64>(matPtr + 32);
  const m12 = load<f64>(matPtr + 40);
  const m20 = load<f64>(matPtr + 48);
  const m21 = load<f64>(matPtr + 56);
  const m22 = load<f64>(matPtr + 64);

  store<f64>(outPtr + 0, m00 * vx + m10 * vy + m20 * vz);
  store<f64>(outPtr + 8, m01 * vx + m11 * vy + m21 * vz);
  store<f64>(outPtr + 16, m02 * vx + m12 * vy + m22 * vz);
}
