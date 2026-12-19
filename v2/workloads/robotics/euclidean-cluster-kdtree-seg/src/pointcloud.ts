export const MAX_RAW_POINTS: i32 = 2560;
export const MAX_OBS_POINTS: i32 = 2048;

// Static SOA buffers for raw LiDAR scan and filtered non-ground obstacle points
export const RAW_X: usize = memory.data(MAX_RAW_POINTS * 4);
export const RAW_Y: usize = memory.data(MAX_RAW_POINTS * 4);
export const RAW_Z: usize = memory.data(MAX_RAW_POINTS * 4);

export const OBS_X: usize = memory.data(MAX_OBS_POINTS * 4);
export const OBS_Y: usize = memory.data(MAX_OBS_POINTS * 4);
export const OBS_Z: usize = memory.data(MAX_OBS_POINTS * 4);

class Rng {
  state: u64;
  constructor(seed: u64) {
    this.state = seed;
  }
  nextU32(): u32 {
    this.state = this.state * 6364136223846793005 + 1442695040888963407;
    return <u32>(this.state >> 32);
  }
  nextF32(): f32 {
    return <f32>(this.nextU32() & 0xFFFFFF) / <f32>16777216.0;
  }
  nextSigned(): f32 {
    return this.nextF32() * <f32>2.0 - <f32>1.0;
  }
}

@inline
function storeRaw(idx: i32, x: f32, y: f32, z: f32): void {
  const off = <usize>idx << 2;
  store<f32>(RAW_X + off, x);
  store<f32>(RAW_Y + off, y);
  store<f32>(RAW_Z + off, z);
}

function addBoxCluster(
  rng: Rng,
  idx: i32,
  count: i32,
  cx: f32,
  cy: f32,
  cz: f32,
  hx: f32,
  hy: f32,
  hz: f32,
  yawCos: f32,
  yawSin: f32
): i32 {
  for (let i: i32 = 0; i < count && idx < MAX_RAW_POINTS; i++) {
    // Concentrate points on visible faces + slight noise (LiDAR surface return)
    const face = rng.nextU32() % 6;
    let lx: f32 = rng.nextSigned() * hx;
    let ly: f32 = rng.nextSigned() * hy;
    let lz: f32 = rng.nextSigned() * hz;
    if (face == 0) lx = hx;
    else if (face == 1) lx = -hx;
    else if (face == 2) ly = hy;
    else if (face == 3) ly = -hy;
    else if (face == 4) lz = hz;
    else lz = -hz;

    const wx = cx + lx * yawCos - ly * yawSin + rng.nextSigned() * <f32>0.03;
    const wy = cy + lx * yawSin + ly * yawCos + rng.nextSigned() * <f32>0.03;
    const wz = cz + lz + rng.nextSigned() * <f32>0.025;
    storeRaw(idx++, wx, wy, wz);
  }
  return idx;
}

export function generateLidarFrame(frameId: i32): i32 {
  const rng = new Rng(0x9E3779B97F4A7C15 ^ (<u64>(frameId + 1) * 0xBF58476D1CE4E5B9));
  let idx: i32 = 0;

  // 1. Sloped road ground plane (~900 points): z = 0.015*x - 0.01*y - 1.75
  const groundCount: i32 = 900;
  for (let i: i32 = 0; i < groundCount && idx < MAX_RAW_POINTS; i++) {
    const x = rng.nextSigned() * <f32>28.0;
    const y = rng.nextSigned() * <f32>16.0;
    const z = <f32>0.015 * x - <f32>0.01 * y - <f32>1.75 + rng.nextSigned() * <f32>0.04;
    storeRaw(idx++, x, y, z);
  }

  const shift = <f32>frameId * <f32>0.85;

  // 2. Pedestrians (6 distinct clusters)
  for (let p: i32 = 0; p < 6; p++) {
    const px: f32 = <f32>-12.0 + <f32>p * <f32>4.6 + shift * (<f32>0.5 + <f32>(p & 1) * <f32>0.4);
    const py: f32 = ((p & 1) == 0 ? <f32>-4.2 : <f32>4.8) + <f32>(p % 3) * <f32>0.6;
    const gz: f32 = <f32>0.015 * px - <f32>0.01 * py - <f32>1.75;
    idx = addBoxCluster(rng, idx, 42, px, py, gz + <f32>0.88, <f32>0.32, <f32>0.30, <f32>0.85, <f32>1.0, <f32>0.0);
  }

  // 3. Cyclists (4 elongated clusters)
  for (let c: i32 = 0; c < 4; c++) {
    const cx: f32 = <f32>-9.0 + <f32>c * <f32>6.8 - shift * <f32>0.7;
    const cy: f32 = (c < 2 ? <f32>-2.1 : <f32>2.4);
    const gz: f32 = <f32>0.015 * cx - <f32>0.01 * cy - <f32>1.75;
    idx = addBoxCluster(rng, idx, 75, cx, cy, gz + <f32>0.82, <f32>0.92, <f32>0.34, <f32>0.78, <f32>0.96, <f32>0.28);
  }

  // 4. Vehicles (5 cars / vans)
  for (let v: i32 = 0; v < 5; v++) {
    const vx: f32 = <f32>-15.0 + <f32>v * <f32>7.5 + shift * (<f32>1.2 - <f32>(v & 1) * <f32>2.0);
    const vy: f32 = (v % 2 == 0 ? <f32>-6.8 : <f32>7.2);
    const gz: f32 = <f32>0.015 * vx - <f32>0.01 * vy - <f32>1.75;
    const isVan = (v == 2);
    const hx: f32 = isVan ? <f32>2.7 : <f32>2.15;
    const hy: f32 = isVan ? <f32>1.05 : <f32>0.92;
    const hz: f32 = isVan ? <f32>1.15 : <f32>0.78;
    idx = addBoxCluster(rng, idx, 165, vx, vy, gz + hz + <f32>0.12, hx, hy, hz, <f32>0.99, <f32>(v & 1 == 0 ? 0.14 : -0.12));
  }

  // 5. Sparse isolated noise returns (filtered out by minPts)
  for (let n: i32 = 0; n < 35 && idx < MAX_RAW_POINTS; n++) {
    const nx = rng.nextSigned() * <f32>25.0;
    const ny = rng.nextSigned() * <f32>14.0;
    const nz = <f32>-0.8 + rng.nextF32() * <f32>2.0;
    storeRaw(idx++, nx, ny, nz);
  }

  return idx;
}
