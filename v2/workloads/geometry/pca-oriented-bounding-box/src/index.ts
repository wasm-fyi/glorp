import "./abort";
import { computeMeanAndCovarianceSIMD, MAX_POINTS, PTR_X, PTR_Y, PTR_Z } from "./simd_pca";
import { EIG_VALS, jacobiEigen3x3, verifyEigenDecomposition } from "./jacobi";
import { fitAndVerifyOBB, OBB_OUT } from "./obb";

@inline
function fnv1a64(h: u64, v: u64): u64 {
  let x = h;
  let w = v;
  for (let i: i32 = 0; i < 8; i++) {
    x = (x ^ (w & 0xff)) * 1099511628211;
    w >>= 8;
  }
  return x;
}

// Signed 16-bit integer deltas table (exercises sign-extension instructions i32.extend16_s)
const ROT_BIAS: usize = memory.data<i16>([
  13, -27, 41, -19, 31, -43, 17, -11,
  23, -37, 29, -13, 37, -29, 19, -31,
]);

function generateRotatedCloud(mode: i32, n: i32): void {
  let rng: u64 = 0x9e3779b97f4a7c15 ^ ((mode as u64 + 1) * 0xbf58476d1ce4e5b9);
  // 3x3 orthonormal rotation matrix built via non-axis-aligned Euler angles
  const a: f32 = 0.58 + (mode as f32) * 0.19;
  const b: f32 = 0.52 + (mode as f32) * 0.17;
  const g: f32 = 0.74 - (mode as f32) * 0.13;
  const ca = Mathf.cos(a); const sa = Mathf.sin(a);
  const cb = Mathf.cos(b); const sb = Mathf.sin(b);
  const cg = Mathf.cos(g); const sg = Mathf.sin(g);

  const r00 = ca * cb;
  const r01 = ca * sb * sg - sa * cg;
  const r02 = ca * sb * cg + sa * sg;
  const r10 = sa * cb;
  const r11 = sa * sb * sg + ca * cg;
  const r12 = sa * sb * cg - ca * sg;
  const r20 = -sb;
  const r21 = cb * sg;
  const r22 = cb * cg;

  const sx: f32 = (mode == 2) ? 9.0 : 6.0;
  const sy: f32 = (mode == 1) ? 2.4 : 1.6;
  const sz: f32 = 0.55;

  const bias = load<i16>(ROT_BIAS + (((mode & 15) as usize) << 1)) as f32;
  const ox: f32 = bias * 0.1;
  const oy: f32 = -bias * 0.05;
  const oz: f32 = bias * 0.03;

  for (let i: i32 = 0; i < n; i++) {
    rng = rng * 6364136223846793005 + 1442695040888963407;
    const u0: f32 = (((rng >> 16) & 0xffff) as f32) / 32768.0 - 1.0;
    rng = rng * 6364136223846793005 + 1442695040888963407;
    const u1: f32 = (((rng >> 16) & 0xffff) as f32) / 32768.0 - 1.0;
    rng = rng * 6364136223846793005 + 1442695040888963407;
    const u2: f32 = (((rng >> 16) & 0xffff) as f32) / 32768.0 - 1.0;

    let lx = u0 * sx;
    let ly = u1 * sy;
    let lz = u2 * sz;
    if (mode == 1) {
      // Ellipsoid shell
      const l: f32 = Mathf.sqrt(u0 * u0 + u1 * u1 + u2 * u2);
      const inv: f32 = l > 1e-4 ? ((1.0 as f32) / l) : (1.0 as f32);
      lx = u0 * inv * sx;
      ly = u1 * inv * sy;
      lz = u2 * inv * sz;
    } else if (mode == 3) {
      // Helical anisotropic beam
      const t: f32 = u0 * 4.5;
      lx = t;
      ly = Mathf.cos(t * 2.0) * 1.1 + u1 * 0.4;
      lz = Mathf.sin(t * 2.0) * 0.45 + u2 * 0.25;
    }

    const wx = ox + r00 * lx + r01 * ly + r02 * lz;
    const wy = oy + r10 * lx + r11 * ly + r12 * lz;
    const wz = oz + r20 * lx + r21 * ly + r22 * lz;

    const off = (i as usize) << 2;
    store<f32>(PTR_X + off, wx);
    store<f32>(PTR_Y + off, wy);
    store<f32>(PTR_Z + off, wz);
  }
}

export function benchmark(): u64 {
  let h: u64 = 14695981039346656037;
  const counts = [512, 768, 1024, 640];

  for (let mode: i32 = 0; mode < 4; mode++) {
    const n = counts[mode];
    if (n > MAX_POINTS) return 0xDEAD0001;
    generateRotatedCloud(mode, n);

    computeMeanAndCovarianceSIMD(n);
    const sweeps = jacobiEigen3x3();
    if (!verifyEigenDecomposition()) return 0xDEAD0002;
    if (!fitAndVerifyOBB(n)) return 0xDEAD0003;

    const obbVol = load<f32>(OBB_OUT + 24);
    const aabbVol = load<f32>(OBB_OUT + 28);
    // Rotated anisotropic clouds must have strictly tighter OBB than AABB!
    if (obbVol <= 0.0 || obbVol >= aabbVol) return 0xDEAD0004;

    h = fnv1a64(h, sweeps as u64);
    h = fnv1a64(h, (Mathf.round(obbVol * 100.0) as i64) as u64);
    h = fnv1a64(h, (Mathf.round(aabbVol * 100.0) as i64) as u64);
    for (let k: i32 = 0; k < 3; k++) {
      const lam = load<f64>(EIG_VALS + ((k as usize) << 3));
      h = fnv1a64(h, (Math.round(lam * 1000.0) as i64) as u64);
    }
    for (let k: i32 = 0; k < 6; k++) {
      const val = load<f32>(OBB_OUT + ((k as usize) << 2));
      h = fnv1a64(h, (Mathf.round(val * 1000.0) as i64) as u64);
    }
  }

  return h;
}
