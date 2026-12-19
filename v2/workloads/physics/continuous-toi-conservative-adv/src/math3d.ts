// Static linear-memory Vec3, Quat, and SIMD128 math helpers (zero heap allocations).

@inline
export function storeVec3(ptr: usize, x: f32, y: f32, z: f32): void {
  store<f32>(ptr, x);
  store<f32>(ptr + 4, y);
  store<f32>(ptr + 8, z);
  store<f32>(ptr + 12, 0.0);
}

@inline
export function dot3(ax: f32, ay: f32, az: f32, bx: f32, by: f32, bz: f32): f32 {
  return ax * bx + ay * by + az * bz;
}

@inline
export function lenSq3(x: f32, y: f32, z: f32): f32 {
  return x * x + y * y + z * z;
}

@inline
export function sqrt32(x: f32): f32 {
  return Mathf.sqrt(x);
}

@inline
export function sinPoly(xIn: f32): f32 {
  const PI: f32 = 3.14159265358979323846;
  const TWO_PI: f32 = 6.28318530717958647692;
  let x = xIn;
  while (x > PI) x -= TWO_PI;
  while (x < -PI) x += TWO_PI;
  // Bhaskara/minimax range reduction to [-pi/2, pi/2]
  if (x > PI * 0.5) x = PI - x;
  else if (x < -PI * 0.5) x = -PI - x;
  const x2 = x * x;
  return x * (1.0 + x2 * (-0.16666667 + x2 * (0.008333333 + x2 * (-0.0001984127 + x2 * 0.000002755732))));
}

@inline
export function cosPoly(xIn: f32): f32 {
  return sinPoly(xIn + 1.5707963267948966);
}

// Quaternion stored at ptr as [x, y, z, w] (16 bytes)
export function quatNormalize(ptr: usize): void {
  const qv = v128.load(ptr);
  const sq = f32x4.mul(qv, qv);
  const s0 = f32x4.extract_lane(sq, 0) + f32x4.extract_lane(sq, 1) +
             f32x4.extract_lane(sq, 2) + f32x4.extract_lane(sq, 3);
  if (s0 > 1e-12) {
    const inv: f32 = <f32>1.0 / Mathf.sqrt(s0);
    v128.store(ptr, f32x4.mul(qv, f32x4.splat(inv)));
  } else {
    store<f32>(ptr, 0.0);
    store<f32>(ptr + 4, 0.0);
    store<f32>(ptr + 8, 0.0);
    store<f32>(ptr + 12, 1.0);
  }
}

// Exponential map integration: q_out = normalize(exp(0.5 * dt * omega) * q0)
export function integrateQuatExp(
  q0Ptr: usize,
  wx: f32, wy: f32, wz: f32,
  dt: f32,
  qOutPtr: usize
): void {
  const wLen = Mathf.sqrt(wx * wx + wy * wy + wz * wz);
  let dx: f32 = 0.0;
  let dy: f32 = 0.0;
  let dz: f32 = 0.0;
  let dw: f32 = 1.0;

  if (wLen > 1e-7) {
    const halfAngle: f32 = 0.5 * wLen * dt;
    const s: f32 = sinPoly(halfAngle) / wLen;
    dx = wx * s;
    dy = wy * s;
    dz = wz * s;
    dw = cosPoly(halfAngle);
  } else {
    const halfDt: f32 = 0.5 * dt;
    dx = wx * halfDt;
    dy = wy * halfDt;
    dz = wz * halfDt;
    dw = 1.0;
  }

  const bx = load<f32>(q0Ptr);
  const by = load<f32>(q0Ptr + 4);
  const bz = load<f32>(q0Ptr + 8);
  const bw = load<f32>(q0Ptr + 12);

  // dq * q0
  store<f32>(qOutPtr,      dw * bx + dx * bw + dy * bz - dz * by);
  store<f32>(qOutPtr + 4,  dw * by - dx * bz + dy * bw + dz * bx);
  store<f32>(qOutPtr + 8,  dw * bz + dx * by - dy * bx + dz * bw);
  store<f32>(qOutPtr + 12, dw * bw - dx * bx - dy * by - dz * bz);
  quatNormalize(qOutPtr);
}

// Rotate local vector v by quaternion qPtr -> writes (rx, ry, rz, 0) into outPtr
@inline
export function quatRotateVec(qPtr: usize, vx: f32, vy: f32, vz: f32, outPtr: usize): void {
  const qx = load<f32>(qPtr);
  const qy = load<f32>(qPtr + 4);
  const qz = load<f32>(qPtr + 8);
  const qw = load<f32>(qPtr + 12);

  const tx: f32 = <f32>2.0 * (qy * vz - qz * vy);
  const ty: f32 = <f32>2.0 * (qz * vx - qx * vz);
  const tz: f32 = <f32>2.0 * (qx * vy - qy * vx);

  store<f32>(outPtr,     vx + qw * tx + (qy * tz - qz * ty));
  store<f32>(outPtr + 4, vy + qw * ty + (qz * tx - qx * tz));
  store<f32>(outPtr + 8, vz + qw * tz + (qx * ty - qy * tx));
  store<f32>(outPtr + 12, 0.0);
}

// Inverse-rotate world vector by unit quaternion qPtr -> writes into outPtr
@inline
export function quatInvRotateVec(qPtr: usize, vx: f32, vy: f32, vz: f32, outPtr: usize): void {
  const qx = -load<f32>(qPtr);
  const qy = -load<f32>(qPtr + 4);
  const qz = -load<f32>(qPtr + 8);
  const qw =  load<f32>(qPtr + 12);

  const tx: f32 = <f32>2.0 * (qy * vz - qz * vy);
  const ty: f32 = <f32>2.0 * (qz * vx - qx * vz);
  const tz: f32 = <f32>2.0 * (qx * vy - qy * vx);

  store<f32>(outPtr,     vx + qw * tx + (qy * tz - qz * ty));
  store<f32>(outPtr + 4, vy + qw * ty + (qz * tx - qx * tz));
  store<f32>(outPtr + 8, vz + qw * tz + (qx * ty - qy * tx));
  store<f32>(outPtr + 12, 0.0);
}
