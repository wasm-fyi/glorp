export const MAX_POINTS: i32 = 1024;
const BUF_BYTES: i32 = MAX_POINTS * 4;

// 16-byte aligned SOA point coordinate buffers in static Wasm memory
export const PTR_X: usize = memory.data(BUF_BYTES);
export const PTR_Y: usize = memory.data(BUF_BYTES);
export const PTR_Z: usize = memory.data(BUF_BYTES);

// Output buffers for covariance & mean
export const COV_OUT: usize = memory.data(64); // 6 x f64 = 48 bytes
export const MEAN_OUT: usize = memory.data(32); // 3 x f32 + aabb vol f32

@inline
function hsumF32x4(v: v128): f32 {
  return (
    f32x4.extract_lane(v, 0) +
    f32x4.extract_lane(v, 1) +
    f32x4.extract_lane(v, 2) +
    f32x4.extract_lane(v, 3)
  );
}

@inline
function hminF32x4(v: v128): f32 {
  const a = Mathf.min(f32x4.extract_lane(v, 0), f32x4.extract_lane(v, 1));
  const b = Mathf.min(f32x4.extract_lane(v, 2), f32x4.extract_lane(v, 3));
  return Mathf.min(a, b);
}

@inline
function hmaxF32x4(v: v128): f32 {
  const a = Mathf.max(f32x4.extract_lane(v, 0), f32x4.extract_lane(v, 1));
  const b = Mathf.max(f32x4.extract_lane(v, 2), f32x4.extract_lane(v, 3));
  return Mathf.max(a, b);
}

export function computeMeanAndCovarianceSIMD(n: i32): void {
  let sumX = f32x4.splat(0.0);
  let sumY = f32x4.splat(0.0);
  let sumZ = f32x4.splat(0.0);

  let minX = f32x4.splat(1e30);
  let minY = f32x4.splat(1e30);
  let minZ = f32x4.splat(1e30);
  let maxX = f32x4.splat(-1e30);
  let maxY = f32x4.splat(-1e30);
  let maxZ = f32x4.splat(-1e30);

  const n4 = n & ~3;
  for (let i: i32 = 0; i < n4; i += 4) {
    const off = (i as usize) << 2;
    const vx = v128.load(PTR_X + off);
    const vy = v128.load(PTR_Y + off);
    const vz = v128.load(PTR_Z + off);
    sumX = f32x4.add(sumX, vx);
    sumY = f32x4.add(sumY, vy);
    sumZ = f32x4.add(sumZ, vz);
    minX = f32x4.min(minX, vx);
    minY = f32x4.min(minY, vy);
    minZ = f32x4.min(minZ, vz);
    maxX = f32x4.max(maxX, vx);
    maxY = f32x4.max(maxY, vy);
    maxZ = f32x4.max(maxZ, vz);
  }

  let sx = hsumF32x4(sumX);
  let sy = hsumF32x4(sumY);
  let sz = hsumF32x4(sumZ);
  let ax0 = hminF32x4(minX);
  let ay0 = hminF32x4(minY);
  let az0 = hminF32x4(minZ);
  let ax1 = hmaxF32x4(maxX);
  let ay1 = hmaxF32x4(maxY);
  let az1 = hmaxF32x4(maxZ);

  for (let i: i32 = n4; i < n; i++) {
    const off = (i as usize) << 2;
    const x = load<f32>(PTR_X + off);
    const y = load<f32>(PTR_Y + off);
    const z = load<f32>(PTR_Z + off);
    sx += x; sy += y; sz += z;
    if (x < ax0) ax0 = x; if (x > ax1) ax1 = x;
    if (y < ay0) ay0 = y; if (y > ay1) ay1 = y;
    if (z < az0) az0 = z; if (z > az1) az1 = z;
  }

  const invN: f32 = 1.0 / (n as f32);
  const mx: f32 = sx * invN;
  const my: f32 = sy * invN;
  const mz: f32 = sz * invN;
  const aabbVol: f32 = (ax1 - ax0) * (ay1 - ay0) * (az1 - az0);

  store<f32>(MEAN_OUT + 0, mx);
  store<f32>(MEAN_OUT + 4, my);
  store<f32>(MEAN_OUT + 8, mz);
  store<f32>(MEAN_OUT + 12, aabbVol);

  const vmx = f32x4.splat(mx);
  const vmy = f32x4.splat(my);
  const vmz = f32x4.splat(mz);

  let cxx = f32x4.splat(0.0);
  let cyy = f32x4.splat(0.0);
  let czz = f32x4.splat(0.0);
  let cxy = f32x4.splat(0.0);
  let cxz = f32x4.splat(0.0);
  let cyz = f32x4.splat(0.0);

  for (let i: i32 = 0; i < n4; i += 4) {
    const off = (i as usize) << 2;
    const dx = f32x4.sub(v128.load(PTR_X + off), vmx);
    const dy = f32x4.sub(v128.load(PTR_Y + off), vmy);
    const dz = f32x4.sub(v128.load(PTR_Z + off), vmz);

    cxx = f32x4.add(cxx, f32x4.mul(dx, dx));
    cyy = f32x4.add(cyy, f32x4.mul(dy, dy));
    czz = f32x4.add(czz, f32x4.mul(dz, dz));
    cxy = f32x4.add(cxy, f32x4.mul(dx, dy));
    cxz = f32x4.add(cxz, f32x4.mul(dx, dz));
    cyz = f32x4.add(cyz, f32x4.mul(dy, dz));
  }

  let sxx: f64 = hsumF32x4(cxx) as f64;
  let syy: f64 = hsumF32x4(cyy) as f64;
  let szz: f64 = hsumF32x4(czz) as f64;
  let sxy: f64 = hsumF32x4(cxy) as f64;
  let sxz: f64 = hsumF32x4(cxz) as f64;
  let syz: f64 = hsumF32x4(cyz) as f64;

  for (let i: i32 = n4; i < n; i++) {
    const off = (i as usize) << 2;
    const dx = (load<f32>(PTR_X + off) - mx) as f64;
    const dy = (load<f32>(PTR_Y + off) - my) as f64;
    const dz = (load<f32>(PTR_Z + off) - mz) as f64;
    sxx += dx * dx; syy += dy * dy; szz += dz * dz;
    sxy += dx * dy; sxz += dx * dz; syz += dy * dz;
  }

  const invNf64: f64 = 1.0 / (n as f64);
  store<f64>(COV_OUT + 0, sxx * invNf64);
  store<f64>(COV_OUT + 8, syy * invNf64);
  store<f64>(COV_OUT + 16, szz * invNf64);
  store<f64>(COV_OUT + 24, sxy * invNf64);
  store<f64>(COV_OUT + 32, sxz * invNf64);
  store<f64>(COV_OUT + 40, syz * invNf64);
}
