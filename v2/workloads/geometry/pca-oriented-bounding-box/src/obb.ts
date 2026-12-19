import { MEAN_OUT, PTR_X, PTR_Y, PTR_Z } from "./simd_pca";
import { getV } from "./jacobi";

export const OBB_OUT: usize = memory.data(48); // center(3), half_ext(3), obb_vol, aabb_vol

@inline
function hmin4(v: v128): f32 {
  const a = Mathf.min(f32x4.extract_lane(v, 0), f32x4.extract_lane(v, 1));
  const b = Mathf.min(f32x4.extract_lane(v, 2), f32x4.extract_lane(v, 3));
  return Mathf.min(a, b);
}

@inline
function hmax4(v: v128): f32 {
  const a = Mathf.max(f32x4.extract_lane(v, 0), f32x4.extract_lane(v, 1));
  const b = Mathf.max(f32x4.extract_lane(v, 2), f32x4.extract_lane(v, 3));
  return Mathf.max(a, b);
}

export function fitAndVerifyOBB(n: i32): bool {
  const e0x = getV(0, 0) as f32; const e0y = getV(1, 0) as f32; const e0z = getV(2, 0) as f32;
  const e1x = getV(0, 1) as f32; const e1y = getV(1, 1) as f32; const e1z = getV(2, 1) as f32;
  const e2x = getV(0, 2) as f32; const e2y = getV(1, 2) as f32; const e2z = getV(2, 2) as f32;

  const ve0x = f32x4.splat(e0x); const ve0y = f32x4.splat(e0y); const ve0z = f32x4.splat(e0z);
  const ve1x = f32x4.splat(e1x); const ve1y = f32x4.splat(e1y); const ve1z = f32x4.splat(e1z);
  const ve2x = f32x4.splat(e2x); const ve2y = f32x4.splat(e2y); const ve2z = f32x4.splat(e2z);

  let min0 = f32x4.splat(1e30); let max0 = f32x4.splat(-1e30);
  let min1 = f32x4.splat(1e30); let max1 = f32x4.splat(-1e30);
  let min2 = f32x4.splat(1e30); let max2 = f32x4.splat(-1e30);

  const n4 = n & ~3;
  for (let i: i32 = 0; i < n4; i += 4) {
    const off = (i as usize) << 2;
    const vx = v128.load(PTR_X + off);
    const vy = v128.load(PTR_Y + off);
    const vz = v128.load(PTR_Z + off);

    const p0 = f32x4.add(f32x4.mul(vx, ve0x), f32x4.add(f32x4.mul(vy, ve0y), f32x4.mul(vz, ve0z)));
    const p1 = f32x4.add(f32x4.mul(vx, ve1x), f32x4.add(f32x4.mul(vy, ve1y), f32x4.mul(vz, ve1z)));
    const p2 = f32x4.add(f32x4.mul(vx, ve2x), f32x4.add(f32x4.mul(vy, ve2y), f32x4.mul(vz, ve2z)));

    min0 = f32x4.min(min0, p0); max0 = f32x4.max(max0, p0);
    min1 = f32x4.min(min1, p1); max1 = f32x4.max(max1, p1);
    min2 = f32x4.min(min2, p2); max2 = f32x4.max(max2, p2);
  }

  let mn0 = hmin4(min0); let mx0 = hmax4(max0);
  let mn1 = hmin4(min1); let mx1 = hmax4(max1);
  let mn2 = hmin4(min2); let mx2 = hmax4(max2);

  for (let i: i32 = n4; i < n; i++) {
    const off = (i as usize) << 2;
    const x = load<f32>(PTR_X + off);
    const y = load<f32>(PTR_Y + off);
    const z = load<f32>(PTR_Z + off);
    const p0 = x * e0x + y * e0y + z * e0z;
    const p1 = x * e1x + y * e1y + z * e1z;
    const p2 = x * e2x + y * e2y + z * e2z;
    if (p0 < mn0) mn0 = p0; if (p0 > mx0) mx0 = p0;
    if (p1 < mn1) mn1 = p1; if (p1 > mx1) mx1 = p1;
    if (p2 < mn2) mn2 = p2; if (p2 > mx2) mx2 = p2;
  }

  const c0: f32 = 0.5 * (mn0 + mx0);
  const c1: f32 = 0.5 * (mn1 + mx1);
  const c2: f32 = 0.5 * (mn2 + mx2);

  const hx: f32 = 0.5 * (mx0 - mn0);
  const hy: f32 = 0.5 * (mx1 - mn1);
  const hz: f32 = 0.5 * (mx2 - mn2);

  const cx: f32 = c0 * e0x + c1 * e1x + c2 * e2x;
  const cy: f32 = c0 * e0y + c1 * e1y + c2 * e2y;
  const cz: f32 = c0 * e0z + c1 * e1z + c2 * e2z;

  const obbVol: f32 = 8.0 * hx * hy * hz;
  const aabbVol: f32 = load<f32>(MEAN_OUT + 12);

  store<f32>(OBB_OUT + 0, cx);
  store<f32>(OBB_OUT + 4, cy);
  store<f32>(OBB_OUT + 8, cz);
  store<f32>(OBB_OUT + 12, hx);
  store<f32>(OBB_OUT + 16, hy);
  store<f32>(OBB_OUT + 20, hz);
  store<f32>(OBB_OUT + 24, obbVol);
  store<f32>(OBB_OUT + 28, aabbVol);

  // Verify every point lies within the fitted OBB extents
  const eps: f32 = 1e-3;
  for (let i: i32 = 0; i < n; i++) {
    const off = (i as usize) << 2;
    const dx = load<f32>(PTR_X + off) - cx;
    const dy = load<f32>(PTR_Y + off) - cy;
    const dz = load<f32>(PTR_Z + off) - cz;
    const u0 = Mathf.abs(dx * e0x + dy * e0y + dz * e0z);
    const u1 = Mathf.abs(dx * e1x + dy * e1y + dz * e1z);
    const u2 = Mathf.abs(dx * e2x + dy * e2y + dz * e2z);
    if (u0 > hx + eps || u1 > hy + eps || u2 > hz + eps) {
      return false;
    }
  }
  return true;
}
