import { MAX_OBS_POINTS, OBS_X, OBS_Y, OBS_Z, RAW_X, RAW_Y, RAW_Z } from "./pointcloud";

const INLIER_FLAGS: usize = memory.data(2560);

/**
 * Deterministic RANSAC ground plane removal + SIMD128 point-to-plane evaluation.
 * Returns number of non-ground obstacle points written into OBS_X/Y/Z.
 */
export function filterGroundRansac(rawCount: i32): i32 {
  let bestA: f32 = 0.0;
  let bestB: f32 = 0.0;
  let bestC: f32 = 1.0;
  let bestD: f32 = 1.75;
  let bestInliers: i32 = -1;

  const thresh: f32 = 0.12;
  let seed: u64 = 0x517CC1B727220A95;

  for (let iter: i32 = 0; iter < 28; iter++) {
    seed = seed * 6364136223846793005 + 1;
    const i0 = <i32>(<u32>(seed >> 32) % <u32>rawCount);
    seed = seed * 6364136223846793005 + 1;
    const i1 = <i32>(<u32>(seed >> 32) % <u32>rawCount);
    seed = seed * 6364136223846793005 + 1;
    const i2 = <i32>(<u32>(seed >> 32) % <u32>rawCount);

    const o0 = <usize>i0 << 2;
    const o1 = <usize>i1 << 2;
    const o2 = <usize>i2 << 2;

    const x0 = load<f32>(RAW_X + o0);
    const y0 = load<f32>(RAW_Y + o0);
    const z0 = load<f32>(RAW_Z + o0);

    const ux = load<f32>(RAW_X + o1) - x0;
    const uy = load<f32>(RAW_Y + o1) - y0;
    const uz = load<f32>(RAW_Z + o1) - z0;

    const vx = load<f32>(RAW_X + o2) - x0;
    const vy = load<f32>(RAW_Y + o2) - y0;
    const vz = load<f32>(RAW_Z + o2) - z0;

    let nx = uy * vz - uz * vy;
    let ny = uz * vx - ux * vz;
    let nz = ux * vy - uy * vx;
    const nLen = Mathf.sqrt(nx * nx + ny * ny + nz * nz);
    if (nLen < <f32>1e-5) continue;

    const inv = <f32>1.0 / nLen;
    nx *= inv;
    ny *= inv;
    nz *= inv;
    if (nz < <f32>0.0) {
      nx = -nx;
      ny = -ny;
      nz = -nz;
    }
    // Road ground normal must be roughly upward
    if (nz < <f32>0.92) continue;

    const d = -(nx * x0 + ny * y0 + nz * z0);

    // Evaluate 4 points in parallel with SIMD128
    const va = f32x4.splat(nx);
    const vb = f32x4.splat(ny);
    const vc = f32x4.splat(nz);
    const vd = f32x4.splat(d);
    const vTh = f32x4.splat(thresh);

    let inliers: i32 = 0;
    let k: i32 = 0;
    for (; k + 4 <= rawCount; k += 4) {
      const off = <usize>k << 2;
      const px = v128.load(RAW_X + off);
      const py = v128.load(RAW_Y + off);
      const pz = v128.load(RAW_Z + off);
      const dist = f32x4.abs(
        f32x4.add(
          f32x4.add(f32x4.mul(va, px), f32x4.mul(vb, py)),
          f32x4.add(f32x4.mul(vc, pz), vd)
        )
      );
      const mask = i32x4.bitmask(f32x4.le(dist, vTh));
      inliers += popcnt<i32>(mask);
    }
    for (; k < rawCount; k++) {
      const off = <usize>k << 2;
      const dist = Mathf.abs(
        nx * load<f32>(RAW_X + off) + ny * load<f32>(RAW_Y + off) + nz * load<f32>(RAW_Z + off) + d
      );
      if (dist <= thresh) inliers++;
    }

    if (inliers > bestInliers) {
      bestInliers = inliers;
      bestA = nx;
      bestB = ny;
      bestC = nz;
      bestD = d;
    }
  }

  memory.fill(INLIER_FLAGS, 0, <usize>rawCount);
  let obsCount: i32 = 0;

  for (let i: i32 = 0; i < rawCount && obsCount < MAX_OBS_POINTS; i++) {
    const off = <usize>i << 2;
    const x = load<f32>(RAW_X + off);
    const y = load<f32>(RAW_Y + off);
    const z = load<f32>(RAW_Z + off);
    const signedDist = bestA * x + bestB * y + bestC * z + bestD;
    // Keep non-ground obstacles above road plane and within LiDAR height band
    if (signedDist > <f32>0.15 && signedDist < <f32>3.2) {
      store<u8>(INLIER_FLAGS + <usize>i, 1);
      const outOff = <usize>obsCount << 2;
      store<f32>(OBS_X + outOff, x);
      store<f32>(OBS_Y + outOff, y);
      store<f32>(OBS_Z + outOff, z);
      obsCount++;
    }
  }

  return obsCount;
}
