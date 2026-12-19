export function mat4Identity(buf: StaticArray<f32>, off: i32): void {
  for (let i: i32 = 0; i < 16; i++) {
    unchecked(buf[off + i] = 0.0);
  }
  unchecked(buf[off + 0] = 1.0);
  unchecked(buf[off + 5] = 1.0);
  unchecked(buf[off + 10] = 1.0);
  unchecked(buf[off + 15] = 1.0);
}

// Column-major 4x4 matrix multiplication: out = a * b
export function mat4Mul(
  out: StaticArray<f32>,
  outOff: i32,
  a: StaticArray<f32>,
  aOff: i32,
  b: StaticArray<f32>,
  bOff: i32
): void {
  for (let c: i32 = 0; c < 4; c++) {
    const b0 = unchecked(b[bOff + c * 4 + 0]);
    const b1 = unchecked(b[bOff + c * 4 + 1]);
    const b2 = unchecked(b[bOff + c * 4 + 2]);
    const b3 = unchecked(b[bOff + c * 4 + 3]);
    for (let r: i32 = 0; r < 4; r++) {
      unchecked(
        out[outOff + c * 4 + r] =
          unchecked(a[aOff + 0 * 4 + r]) * b0 +
          unchecked(a[aOff + 1 * 4 + r]) * b1 +
          unchecked(a[aOff + 2 * 4 + r]) * b2 +
          unchecked(a[aOff + 3 * 4 + r]) * b3
      );
    }
  }
}

export function mat4FromTRS(
  out: StaticArray<f32>,
  off: i32,
  tx: f32,
  ty: f32,
  tz: f32,
  qx: f32,
  qy: f32,
  qz: f32,
  qw: f32,
  sx: f32,
  sy: f32,
  sz: f32
): void {
  const x2 = qx + qx;
  const y2 = qy + qy;
  const z2 = qz + qz;
  const xx = qx * x2;
  const xy = qx * y2;
  const xz = qx * z2;
  const yy = qy * y2;
  const yz = qy * z2;
  const zz = qz * z2;
  const wx = qw * x2;
  const wy = qw * y2;
  const wz = qw * z2;

  unchecked(out[off + 0] = (1.0 - (yy + zz)) * sx);
  unchecked(out[off + 1] = (xy + wz) * sx);
  unchecked(out[off + 2] = (xz - wy) * sx);
  unchecked(out[off + 3] = 0.0);

  unchecked(out[off + 4] = (xy - wz) * sy);
  unchecked(out[off + 5] = (1.0 - (xx + zz)) * sy);
  unchecked(out[off + 6] = (yz + wx) * sy);
  unchecked(out[off + 7] = 0.0);

  unchecked(out[off + 8] = (xz + wy) * sz);
  unchecked(out[off + 9] = (yz - wx) * sz);
  unchecked(out[off + 10] = (1.0 - (xx + yy)) * sz);
  unchecked(out[off + 11] = 0.0);

  unchecked(out[off + 12] = tx);
  unchecked(out[off + 13] = ty);
  unchecked(out[off + 14] = tz);
  unchecked(out[off + 15] = 1.0);
}

// Exact 4x4 affine matrix inverse (column-major)
export function mat4Invert(
  out: StaticArray<f32>,
  outOff: i32,
  m: StaticArray<f32>,
  mOff: i32
): bool {
  const a00 = unchecked(m[mOff + 0]);
  const a01 = unchecked(m[mOff + 1]);
  const a02 = unchecked(m[mOff + 2]);
  const a03 = unchecked(m[mOff + 3]);
  const a10 = unchecked(m[mOff + 4]);
  const a11 = unchecked(m[mOff + 5]);
  const a12 = unchecked(m[mOff + 6]);
  const a13 = unchecked(m[mOff + 7]);
  const a20 = unchecked(m[mOff + 8]);
  const a21 = unchecked(m[mOff + 9]);
  const a22 = unchecked(m[mOff + 10]);
  const a23 = unchecked(m[mOff + 11]);
  const a30 = unchecked(m[mOff + 12]);
  const a31 = unchecked(m[mOff + 13]);
  const a32 = unchecked(m[mOff + 14]);
  const a33 = unchecked(m[mOff + 15]);

  const b00 = a00 * a11 - a01 * a10;
  const b01 = a00 * a12 - a02 * a10;
  const b02 = a00 * a13 - a03 * a10;
  const b03 = a01 * a12 - a02 * a11;
  const b04 = a01 * a13 - a03 * a11;
  const b05 = a02 * a13 - a03 * a12;
  const b06 = a20 * a31 - a21 * a30;
  const b07 = a20 * a32 - a22 * a30;
  const b08 = a20 * a33 - a23 * a30;
  const b09 = a21 * a32 - a22 * a31;
  const b10 = a21 * a33 - a23 * a31;
  const b11 = a22 * a33 - a23 * a32;

  const det = b00 * b11 - b01 * b10 + b02 * b09 + b03 * b08 - b04 * b07 + b05 * b06;
  if (Mathf.abs(det) < 1e-12) return false;
  const invDet: f32 = 1.0 / det;

  unchecked(out[outOff + 0] = (a11 * b11 - a12 * b10 + a13 * b09) * invDet);
  unchecked(out[outOff + 1] = (a02 * b10 - a01 * b11 - a03 * b09) * invDet);
  unchecked(out[outOff + 2] = (a31 * b05 - a32 * b04 + a33 * b03) * invDet);
  unchecked(out[outOff + 3] = (a22 * b04 - a21 * b05 - a23 * b03) * invDet);
  unchecked(out[outOff + 4] = (a12 * b08 - a10 * b11 - a13 * b07) * invDet);
  unchecked(out[outOff + 5] = (a00 * b11 - a02 * b08 + a03 * b07) * invDet);
  unchecked(out[outOff + 6] = (a32 * b02 - a30 * b05 - a33 * b01) * invDet);
  unchecked(out[outOff + 7] = (a20 * b05 - a22 * b02 + a23 * b01) * invDet);
  unchecked(out[outOff + 8] = (a10 * b10 - a11 * b08 + a13 * b06) * invDet);
  unchecked(out[outOff + 9] = (a01 * b08 - a00 * b10 - a03 * b06) * invDet);
  unchecked(out[outOff + 10] = (a30 * b04 - a31 * b02 + a33 * b00) * invDet);
  unchecked(out[outOff + 11] = (a21 * b02 - a20 * b04 - a23 * b00) * invDet);
  unchecked(out[outOff + 12] = (a11 * b07 - a10 * b09 - a12 * b06) * invDet);
  unchecked(out[outOff + 13] = (a00 * b09 - a01 * b07 + a02 * b06) * invDet);
  unchecked(out[outOff + 14] = (a31 * b01 - a30 * b03 - a32 * b00) * invDet);
  unchecked(out[outOff + 15] = (a20 * b03 - a21 * b01 + a22 * b00) * invDet);
  return true;
}

// Compute 3x3 inverse-transpose of upper-left 3x3 of column-major Mat4 -> packed 9-float Mat3
export function mat3NormalFromMat4(
  out: StaticArray<f32>,
  outOff: i32,
  m: StaticArray<f32>,
  mOff: i32
): void {
  const m00 = unchecked(m[mOff + 0]);
  const m01 = unchecked(m[mOff + 1]);
  const m02 = unchecked(m[mOff + 2]);
  const m10 = unchecked(m[mOff + 4]);
  const m11 = unchecked(m[mOff + 5]);
  const m12 = unchecked(m[mOff + 6]);
  const m20 = unchecked(m[mOff + 8]);
  const m21 = unchecked(m[mOff + 9]);
  const m22 = unchecked(m[mOff + 10]);

  const c00 = m11 * m22 - m12 * m21;
  const c01 = m12 * m20 - m10 * m22;
  const c02 = m10 * m21 - m11 * m20;

  const c10 = m02 * m21 - m01 * m22;
  const c11 = m00 * m22 - m02 * m20;
  const c12 = m01 * m20 - m00 * m21;

  const c20 = m01 * m12 - m02 * m11;
  const c21 = m02 * m10 - m00 * m12;
  const c22 = m00 * m11 - m01 * m10;

  const det = m00 * c00 + m01 * c01 + m02 * c02;
  const invDet: f32 = Mathf.abs(det) > 1e-10 ? 1.0 / det : 1.0;

  // Cofactor matrix IS transpose(adjugate); stored column-major for normal multiplication
  unchecked(out[outOff + 0] = c00 * invDet);
  unchecked(out[outOff + 1] = c01 * invDet);
  unchecked(out[outOff + 2] = c02 * invDet);

  unchecked(out[outOff + 3] = c10 * invDet);
  unchecked(out[outOff + 4] = c11 * invDet);
  unchecked(out[outOff + 5] = c12 * invDet);

  unchecked(out[outOff + 6] = c20 * invDet);
  unchecked(out[outOff + 7] = c21 * invDet);
  unchecked(out[outOff + 8] = c22 * invDet);
}

export const tmpQuat = new StaticArray<f32>(4);

export function setQuatFromEulerXYZ(rx: f32, ry: f32, rz: f32, out: StaticArray<f32>, off: i32): void {
  const cx = Mathf.cos(rx * 0.5);
  const sx = Mathf.sin(rx * 0.5);
  const cy = Mathf.cos(ry * 0.5);
  const sy = Mathf.sin(ry * 0.5);
  const cz = Mathf.cos(rz * 0.5);
  const sz = Mathf.sin(rz * 0.5);

  const qx = sx * cy * cz - cx * sy * sz;
  const qy = cx * sy * cz + sx * cy * sz;
  const qz = cx * cy * sz - sx * sy * cz;
  const qw = cx * cy * cz + sx * sy * sz;
  const len = Mathf.sqrt(qx * qx + qy * qy + qz * qz + qw * qw);
  const inv: f32 = len > 1e-8 ? 1.0 / len : 1.0;
  unchecked(out[off + 0] = qx * inv);
  unchecked(out[off + 1] = qy * inv);
  unchecked(out[off + 2] = qz * inv);
  unchecked(out[off + 3] = qw * inv);
}

export function slerpQuat(
  a: StaticArray<f32>,
  aOff: i32,
  b: StaticArray<f32>,
  bOff: i32,
  t: f32,
  out: StaticArray<f32>,
  outOff: i32
): void {
  let ax = unchecked(a[aOff + 0]);
  let ay = unchecked(a[aOff + 1]);
  let az = unchecked(a[aOff + 2]);
  let aw = unchecked(a[aOff + 3]);

  let bx = unchecked(b[bOff + 0]);
  let by = unchecked(b[bOff + 1]);
  let bz = unchecked(b[bOff + 2]);
  let bw = unchecked(b[bOff + 3]);

  let dot = ax * bx + ay * by + az * bz + aw * bw;
  if (dot < 0.0) {
    dot = -dot;
    bx = -bx;
    by = -by;
    bz = -bz;
    bw = -bw;
  }

  let s0: f32;
  let s1: f32;
  if (dot > 0.9995) {
    s0 = 1.0 - t;
    s1 = t;
  } else {
    const theta0 = Mathf.acos(dot);
    const theta = theta0 * t;
    const sinTheta = Mathf.sin(theta);
    const sinTheta0 = Mathf.sin(theta0);
    s0 = Mathf.cos(theta) - dot * sinTheta / sinTheta0;
    s1 = sinTheta / sinTheta0;
  }

  const rx = s0 * ax + s1 * bx;
  const ry = s0 * ay + s1 * by;
  const rz = s0 * az + s1 * bz;
  const rw = s0 * aw + s1 * bw;
  const inv: f32 = <f32>(1.0 / Mathf.sqrt(rx * rx + ry * ry + rz * rz + rw * rw));
  unchecked(out[outOff + 0] = rx * inv);
  unchecked(out[outOff + 1] = ry * inv);
  unchecked(out[outOff + 2] = rz * inv);
  unchecked(out[outOff + 3] = rw * inv);
}
