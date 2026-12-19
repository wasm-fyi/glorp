import { GRID_SIZE, MAT_AIR, MAT_WATER, getVoxel, inBounds } from "./voxel";

// Static hit result slots (avoids GC/heap allocation)
export let hitValid: bool = false;
export let hitX: i32 = 0;
export let hitY: i32 = 0;
export let hitZ: i32 = 0;
export let hitMat: u8 = 0;
export let hitAxis: i32 = 0;
export let hitSign: i32 = 0;
export let hitT: f32 = 0.0;
export let hitU: f32 = 0.0;
export let hitV: f32 = 0.0;

@inline
function clamp01(x: f32): f32 {
  if (x < 0.0) return 0.0;
  if (x > 1.0) return 1.0;
  return x;
}

// Amanatides & Woo (1987) 3D DDA fast voxel traversal across the 64x64x64 grid.
export function traceVoxelDDA(
  ox: f32,
  oy: f32,
  oz: f32,
  dx: f32,
  dy: f32,
  dz: f32,
  maxSteps: i32,
  stopOnWater: bool
): bool {
  hitValid = false;

  // Clip ray to [0, GRID_SIZE]^3 bounding box if starting outside
  let tEnter: f32 = 0.0;
  let tExit: f32 = 1e9;
  let enterAxis: i32 = 1;
  let enterSign: i32 = 1;

  // X slab
  if (Mathf.abs(dx) < 1e-8) {
    if (ox < 0.0 || ox >= <f32>GRID_SIZE) return false;
  } else {
    const invX: f32 = 1.0 / dx;
    let t1: f32 = (0.0 - ox) * invX;
    let t2: f32 = (<f32>GRID_SIZE - ox) * invX;
    let s: i32 = -1;
    if (t1 > t2) {
      const tmp: f32 = t1; t1 = t2; t2 = tmp;
      s = 1;
    }
    if (t1 > tEnter) { tEnter = t1; enterAxis = 0; enterSign = s; }
    if (t2 < tExit) tExit = t2;
    if (tEnter > tExit) return false;
  }

  // Y slab
  if (Mathf.abs(dy) < 1e-8) {
    if (oy < 0.0 || oy >= <f32>GRID_SIZE) return false;
  } else {
    const invY: f32 = 1.0 / dy;
    let t1: f32 = (0.0 - oy) * invY;
    let t2: f32 = (<f32>GRID_SIZE - oy) * invY;
    let s: i32 = -1;
    if (t1 > t2) {
      const tmp: f32 = t1; t1 = t2; t2 = tmp;
      s = 1;
    }
    if (t1 > tEnter) { tEnter = t1; enterAxis = 1; enterSign = s; }
    if (t2 < tExit) tExit = t2;
    if (tEnter > tExit) return false;
  }

  // Z slab
  if (Mathf.abs(dz) < 1e-8) {
    if (oz < 0.0 || oz >= <f32>GRID_SIZE) return false;
  } else {
    const invZ: f32 = 1.0 / dz;
    let t1: f32 = (0.0 - oz) * invZ;
    let t2: f32 = (<f32>GRID_SIZE - oz) * invZ;
    let s: i32 = -1;
    if (t1 > t2) {
      const tmp: f32 = t1; t1 = t2; t2 = tmp;
      s = 1;
    }
    if (t1 > tEnter) { tEnter = t1; enterAxis = 2; enterSign = s; }
    if (t2 < tExit) tExit = t2;
    if (tEnter > tExit) return false;
  }

  const startT: f32 = tEnter > 0.0 ? tEnter + <f32>1e-4 : <f32>0.0;
  const sx: f32 = ox + dx * startT;
  const sy: f32 = oy + dy * startT;
  const sz: f32 = oz + dz * startT;

  let vx = <i32>Mathf.floor(sx);
  let vy = <i32>Mathf.floor(sy);
  let vz = <i32>Mathf.floor(sz);

  // Clamp entry cell slightly in case float rounding lands at 64.0
  if (vx < 0) vx = 0; else if (vx >= GRID_SIZE) vx = GRID_SIZE - 1;
  if (vy < 0) vy = 0; else if (vy >= GRID_SIZE) vy = GRID_SIZE - 1;
  if (vz < 0) vz = 0; else if (vz >= GRID_SIZE) vz = GRID_SIZE - 1;

  const stepX: i32 = dx >= 0.0 ? 1 : -1;
  const stepY: i32 = dy >= 0.0 ? 1 : -1;
  const stepZ: i32 = dz >= 0.0 ? 1 : -1;

  const tDeltaX: f32 = Mathf.abs(dx) > 1e-8 ? Mathf.abs(1.0 / dx) : 1e9;
  const tDeltaY: f32 = Mathf.abs(dy) > 1e-8 ? Mathf.abs(1.0 / dy) : 1e9;
  const tDeltaZ: f32 = Mathf.abs(dz) > 1e-8 ? Mathf.abs(1.0 / dz) : 1e9;

  const nextX: f32 = <f32>(vx + (stepX > 0 ? 1 : 0));
  const nextY: f32 = <f32>(vy + (stepY > 0 ? 1 : 0));
  const nextZ: f32 = <f32>(vz + (stepZ > 0 ? 1 : 0));

  let tMaxX: f32 = Mathf.abs(dx) > 1e-8 ? (nextX - sx) / dx : 1e9;
  let tMaxY: f32 = Mathf.abs(dy) > 1e-8 ? (nextY - sy) / dy : 1e9;
  let tMaxZ: f32 = Mathf.abs(dz) > 1e-8 ? (nextZ - sz) / dz : 1e9;

  let lastAxis: i32 = enterAxis;
  let lastSign: i32 = enterSign;
  let curT: f32 = 0.0;

  for (let step: i32 = 0; step < maxSteps; step++) {
    if (!inBounds(vx, vy, vz)) break;

    const mat = getVoxel(vx, vy, vz);
    if (mat != MAT_AIR && (stopOnWater || mat != MAT_WATER)) {
      const totalT = startT + curT;
      const hx = ox + dx * totalT;
      const hy = oy + dy * totalT;
      const hz = oz + dz * totalT;

      hitValid = true;
      hitX = vx;
      hitY = vy;
      hitZ = vz;
      hitMat = mat;
      hitAxis = lastAxis;
      hitSign = lastSign;
      hitT = totalT;

      if (lastAxis == 0) {
        hitU = clamp01(hy - <f32>vy);
        hitV = clamp01(hz - <f32>vz);
      } else if (lastAxis == 1) {
        hitU = clamp01(hx - <f32>vx);
        hitV = clamp01(hz - <f32>vz);
      } else {
        hitU = clamp01(hx - <f32>vx);
        hitV = clamp01(hy - <f32>vy);
      }
      return true;
    }

    if (tMaxX < tMaxY) {
      if (tMaxX < tMaxZ) {
        curT = tMaxX;
        vx += stepX;
        tMaxX += tDeltaX;
        lastAxis = 0;
        lastSign = -stepX;
      } else {
        curT = tMaxZ;
        vz += stepZ;
        tMaxZ += tDeltaZ;
        lastAxis = 2;
        lastSign = -stepZ;
      }
    } else {
      if (tMaxY < tMaxZ) {
        curT = tMaxY;
        vy += stepY;
        tMaxY += tDeltaY;
        lastAxis = 1;
        lastSign = -stepY;
      } else {
        curT = tMaxZ;
        vz += stepZ;
        tMaxZ += tDeltaZ;
        lastAxis = 2;
        lastSign = -stepZ;
      }
    }
  }

  return false;
}
