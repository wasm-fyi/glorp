// Flat-buffer 3D vector and quaternion helpers (zero allocation under stub runtime)

export function dot3(ax: f64, ay: f64, az: f64, bx: f64, by: f64, bz: f64): f64 {
  return ax * bx + ay * by + az * bz;
}

export function rotateVecByQuatX(qx: f64, qy: f64, qz: f64, qw: f64, vx: f64, vy: f64, vz: f64): f64 {
  const tx = 2.0 * (qy * vz - qz * vy);
  const ty = 2.0 * (qz * vx - qx * vz);
  const tz = 2.0 * (qx * vy - qy * vx);
  return vx + qw * tx + (qy * tz - qz * ty);
}

export function rotateVecByQuatY(qx: f64, qy: f64, qz: f64, qw: f64, vx: f64, vy: f64, vz: f64): f64 {
  const tx = 2.0 * (qy * vz - qz * vy);
  const ty = 2.0 * (qz * vx - qx * vz);
  const tz = 2.0 * (qx * vy - qy * vx);
  return vy + qw * ty + (qz * tx - qx * tz);
}

export function rotateVecByQuatZ(qx: f64, qy: f64, qz: f64, qw: f64, vx: f64, vy: f64, vz: f64): f64 {
  const tx = 2.0 * (qy * vz - qz * vy);
  const ty = 2.0 * (qz * vx - qx * vz);
  const tz = 2.0 * (qx * vy - qy * vx);
  return vz + qw * tz + (qx * ty - qy * tx);
}
