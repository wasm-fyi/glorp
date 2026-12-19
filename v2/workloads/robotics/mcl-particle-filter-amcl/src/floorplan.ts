export const MAP_W: i32 = 128;
export const MAP_H: i32 = 128;
export const MAP_CELLS: i32 = MAP_W * MAP_H;
export const MAP_RES: f32 = 0.20; // 25.6m x 25.6m floorplan
export const INV_RES: f32 = 5.0;

export const NUM_BEAMS: i32 = 24;
export const MAX_RANGE: f32 = 10.0;

export const OCC_GRID: usize = memory.data(16384);          // u8[128*128]: 1 = occupied, 0 = free
export const LOG_LIKELIHOOD: usize = memory.data(16384 * 4); // f32[128*128]
export const SCAN_RANGES: usize = memory.data(32 * 4);       // f32[32]
export const SCAN_ANGLES: usize = memory.data(32 * 4);       // f32[32]

// Scratch buffers for Felzenszwalb-Huttenlocher exact Euclidean distance transform
const EDT_F: usize = memory.data(128 * 4);
const EDT_D: usize = memory.data(16384 * 4);
const EDT_V: usize = memory.data(128 * 4);
const EDT_Z: usize = memory.data(129 * 4);

@inline
function setRect(x0: i32, y0: i32, x1: i32, y1: i32, val: u8): void {
  for (let y: i32 = y0; y < y1; y++) {
    for (let x: i32 = x0; x < x1; x++) {
      store<u8>(OCC_GRID + <usize>(y * MAP_W + x), val);
    }
  }
}

function edt1d(n: i32): void {
  let k: i32 = 0;
  store<i32>(EDT_V, 0);
  store<f32>(EDT_Z, -1e20);
  store<f32>(EDT_Z + 4, 1e20);

  for (let q: i32 = 1; q < n; q++) {
    const fq = load<f32>(EDT_F + (<usize>q << 2));
    let s: f32 = 0.0;
    while (true) {
      const vk = load<i32>(EDT_V + (<usize>k << 2));
      const fvk = load<f32>(EDT_F + (<usize>vk << 2));
      const denom = <f32>(<i32>2 * (q - vk));
      s = ((fq + <f32>(q * q)) - (fvk + <f32>(vk * vk))) / denom;
      if (s > load<f32>(EDT_Z + (<usize>k << 2))) break;
      k--;
      if (k < 0) {
        k = 0;
        break;
      }
    }
    k++;
    store<i32>(EDT_V + (<usize>k << 2), q);
    store<f32>(EDT_Z + (<usize>k << 2), s);
    store<f32>(EDT_Z + (<usize>(k + 1) << 2), 1e20);
  }

  k = 0;
  for (let q: i32 = 0; q < n; q++) {
    while (load<f32>(EDT_Z + (<usize>(k + 1) << 2)) < <f32>q) k++;
    const vk = load<i32>(EDT_V + (<usize>k << 2));
    const dq = <f32>(q - vk);
    const val = dq * dq + load<f32>(EDT_F + (<usize>vk << 2));
    store<f32>(EDT_F + (<usize>q << 2), val);
  }
}

export function buildOfficeFloorplanAndLikelihood(): void {
  memory.fill(OCC_GRID, 0, <usize>MAP_CELLS);

  // Outer perimeter walls
  setRect(0, 0, MAP_W, 2, 1);
  setRect(0, MAP_H - 2, MAP_W, MAP_H, 1);
  setRect(0, 0, 2, MAP_H, 1);
  setRect(MAP_W - 2, 0, MAP_W, MAP_H, 1);

  // Asymmetric rooms, hallways, pillars, and L-shaped partitions so localization is unambiguous
  setRect(36, 2, 38, 52, 1);
  setRect(36, 68, 38, 126, 1); // Wide doorway y=[52..68]

  setRect(82, 2, 84, 38, 1);
  setRect(82, 54, 84, 96, 1);
  setRect(82, 110, 84, 126, 1);

  setRect(2, 46, 22, 48, 1);
  setRect(38, 84, 68, 86, 1);
  setRect(84, 42, 112, 44, 1);
  setRect(94, 80, 126, 82, 1);

  // Asymmetric furniture blocks & conference table
  setRect(12, 16, 24, 28, 1);
  setRect(14, 72, 24, 98, 1);
  setRect(50, 20, 68, 30, 1);
  setRect(54, 52, 62, 64, 1);
  setRect(48, 102, 70, 114, 1);
  setRect(96, 14, 114, 26, 1);
  setRect(102, 56, 114, 68, 1);
  setRect(96, 98, 108, 114, 1);

  // Compute exact 2D Euclidean Distance Transform to nearest occupied cell
  for (let y: i32 = 0; y < MAP_H; y++) {
    for (let x: i32 = 0; x < MAP_W; x++) {
      const occ = load<u8>(OCC_GRID + <usize>(y * MAP_W + x));
      store<f32>(EDT_F + (<usize>x << 2), occ != 0 ? <f32>0.0 : <f32>1e9);
    }
    edt1d(MAP_W);
    for (let x: i32 = 0; x < MAP_W; x++) {
      store<f32>(EDT_D + (<usize>(y * MAP_W + x) << 2), load<f32>(EDT_F + (<usize>x << 2)));
    }
  }

  for (let x: i32 = 0; x < MAP_W; x++) {
    for (let y: i32 = 0; y < MAP_H; y++) {
      store<f32>(EDT_F + (<usize>y << 2), load<f32>(EDT_D + (<usize>(y * MAP_W + x) << 2)));
    }
    edt1d(MAP_H);
    for (let y: i32 = 0; y < MAP_H; y++) {
      const d2Meters = load<f32>(EDT_F + (<usize>y << 2)) * (MAP_RES * MAP_RES);
      const sigma2: f32 = 0.45 * 0.45;
      const pHit = Mathf.exp(-0.5 * d2Meters / sigma2);
      const pTotal = <f32>0.92 * pHit + <f32>0.008;
      store<f32>(LOG_LIKELIHOOD + (<usize>(y * MAP_W + x) << 2), Mathf.log(pTotal));
    }
  }
}

export function simulateLidarScan(rx: f32, ry: f32, rth: f32, rngSeed: u64): void {
  let rng = rngSeed;
  const stepDist: f32 = 0.08;
  const fov: f32 = 4.71238898; // 270-degree front LiDAR FOV

  for (let b: i32 = 0; b < NUM_BEAMS; b++) {
    const relAng = -fov * <f32>0.5 + fov * (<f32>b / <f32>(NUM_BEAMS - 1));
    store<f32>(SCAN_ANGLES + (<usize>b << 2), relAng);

    const ang = rth + relAng;
    const dx = Mathf.cos(ang);
    const dy = Mathf.sin(ang);

    let dist: f32 = 0.15;
    while (dist < MAX_RANGE) {
      const wx = rx + dx * dist;
      const wy = ry + dy * dist;
      const gx = <i32>(wx * INV_RES);
      const gy = <i32>(wy * INV_RES);
      if (gx < 0 || gx >= MAP_W || gy < 0 || gy >= MAP_H) break;
      if (load<u8>(OCC_GRID + <usize>(gy * MAP_W + gx)) != 0) break;
      dist += stepDist;
    }

    rng = rng * 6364136223846793005 + 1442695040888963407;
    const noise = (<f32>(<u32>(rng >> 32) & 0xFFFF) / <f32>65536.0 - <f32>0.5) * <f32>0.06;
    let r = dist + noise;
    if (r < <f32>0.12) r = <f32>0.12;
    if (r > MAX_RANGE) r = MAX_RANGE;
    store<f32>(SCAN_RANGES + (<usize>b << 2), r);
  }
}
