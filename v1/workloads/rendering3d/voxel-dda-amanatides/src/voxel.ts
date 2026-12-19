export const GRID_SIZE: i32 = 64;
export const GRID_MASK: i32 = 63;
export const GRID_SHIFT_Y: i32 = 6;
export const GRID_SHIFT_Z: i32 = 12;
export const GRID_TOTAL: i32 = 64 * 64 * 64; // 262144 bytes

export const MAT_AIR: u8 = 0;
export const MAT_GRASS: u8 = 1;
export const MAT_STONE: u8 = 2;
export const MAT_DIRT: u8 = 3;
export const MAT_WOOD: u8 = 4;
export const MAT_LEAVES: u8 = 5;
export const MAT_WATER: u8 = 6;
export const MAT_GLOW: u8 = 7;

// Static 256 KiB voxel grid (zero heap allocations)
export const VOXEL_PTR: usize = memory.data(262144);

@inline
export function voxelIndex(x: i32, y: i32, z: i32): i32 {
  return (z << GRID_SHIFT_Z) | (y << GRID_SHIFT_Y) | x;
}

@inline
export function inBounds(x: i32, y: i32, z: i32): bool {
  return (
    (x as u32) < (GRID_SIZE as u32) &&
    (y as u32) < (GRID_SIZE as u32) &&
    (z as u32) < (GRID_SIZE as u32)
  );
}

@inline
export function getVoxel(x: i32, y: i32, z: i32): u8 {
  if (!inBounds(x, y, z)) return MAT_AIR;
  return load<u8>(VOXEL_PTR + (<usize>voxelIndex(x, y, z)));
}

@inline
export function setVoxel(x: i32, y: i32, z: i32, mat: u8): void {
  if (!inBounds(x, y, z)) return;
  store<u8>(VOXEL_PTR + (<usize>voxelIndex(x, y, z)), mat);
}

@inline
export function isOpaque(mat: u8): bool {
  return mat != MAT_AIR && mat != MAT_WATER;
}

@inline
function hashInt3(x: i32, y: i32, z: i32, seed: u32): f32 {
  let h: u32 = (<u32>x) * 374761393 + (<u32>y) * 668265263 + (<u32>z) * 2147483647 + seed * 1597334677;
  h = (h ^ (h >> 13)) * 1274126177;
  h = h ^ (h >> 16);
  return <f32>(h & 0xffff) / 65535.0;
}

@inline
function smoothstep(t: f32): f32 {
  return t * t * (3.0 - 2.0 * t);
}

function noise2D(x: f32, z: f32, seed: u32): f32 {
  const ix = <i32>Mathf.floor(x);
  const iz = <i32>Mathf.floor(z);
  const fx = smoothstep(x - <f32>ix);
  const fz = smoothstep(z - <f32>iz);

  const a = hashInt3(ix, 0, iz, seed);
  const b = hashInt3(ix + 1, 0, iz, seed);
  const c = hashInt3(ix, 0, iz + 1, seed);
  const d = hashInt3(ix + 1, 0, iz + 1, seed);

  const ab = a + (b - a) * fx;
  const cd = c + (d - c) * fx;
  return ab + (cd - ab) * fz;
}

function noise3D(x: f32, y: f32, z: f32, seed: u32): f32 {
  const ix = <i32>Mathf.floor(x);
  const iy = <i32>Mathf.floor(y);
  const iz = <i32>Mathf.floor(z);
  const fx = smoothstep(x - <f32>ix);
  const fy = smoothstep(y - <f32>iy);
  const fz = smoothstep(z - <f32>iz);

  const n000 = hashInt3(ix, iy, iz, seed);
  const n100 = hashInt3(ix + 1, iy, iz, seed);
  const n010 = hashInt3(ix, iy + 1, iz, seed);
  const n110 = hashInt3(ix + 1, iy + 1, iz, seed);
  const n001 = hashInt3(ix, iy, iz + 1, seed);
  const n101 = hashInt3(ix + 1, iy, iz + 1, seed);
  const n011 = hashInt3(ix, iy + 1, iz + 1, seed);
  const n111 = hashInt3(ix + 1, iy + 1, iz + 1, seed);

  const nx00 = n000 + (n100 - n000) * fx;
  const nx10 = n010 + (n110 - n010) * fx;
  const nx01 = n001 + (n101 - n001) * fx;
  const nx11 = n011 + (n111 - n011) * fx;

  const nxy0 = nx00 + (nx10 - nx00) * fy;
  const nxy1 = nx01 + (nx11 - nx01) * fy;
  return nxy0 + (nxy1 - nxy0) * fz;
}

function placeTree(cx: i32, baseY: i32, cz: i32, height: i32): void {
  for (let dy: i32 = 0; dy < height; dy++) {
    setVoxel(cx, baseY + dy, cz, MAT_WOOD);
  }
  const topY = baseY + height;
  for (let dy: i32 = -2; dy <= 2; dy++) {
    const r: i32 = dy == 2 ? 1 : 2;
    for (let dz: i32 = -r; dz <= r; dz++) {
      for (let dx: i32 = -r; dx <= r; dx++) {
        if (dx * dx + dz * dz + dy * dy <= 5) {
          if (getVoxel(cx + dx, topY + dy, cz + dz) == MAT_AIR) {
            setVoxel(cx + dx, topY + dy, cz + dz, MAT_LEAVES);
          }
        }
      }
    }
  }
}

export function clearVoxelWorld(): void {
  for (let i: i32 = 0; i < GRID_TOTAL; i++) {
    store<u8>(VOXEL_PTR + <usize>i, MAT_AIR);
  }
}

export function buildVoxelWorld(seed: u32): void {
  clearVoxelWorld();
  const seaLevel: i32 = 16;

  for (let z: i32 = 0; z < GRID_SIZE; z++) {
    for (let x: i32 = 0; x < GRID_SIZE; x++) {
      const fx = <f32>x * 0.065;
      const fz = <f32>z * 0.065;
      const n1 = noise2D(fx, fz, seed);
      const n2 = noise2D(fx * 2.1 + 7.3, fz * 2.1 - 3.9, seed + 17) * 0.5;
      const ridge = Mathf.abs(noise2D(fx * 1.3 - 4.0, fz * 1.3 + 9.0, seed + 53) - 0.5) * 2.0;

      let h = <i32>(11.0 + n1 * 18.0 + n2 * 10.0 + (1.0 - ridge) * 11.0);
      if (h > 46) h = 46;
      if (h < 6) h = 6;

      for (let y: i32 = 0; y < GRID_SIZE; y++) {
        if (y <= h) {
          // Carve 3D cave overhang / tunnel pocket inside taller hills
          let carved = false;
          if (y > 6 && y < h - 2) {
            const c3 = noise3D(<f32>x * 0.11, <f32>y * 0.14, <f32>z * 0.11, seed + 91);
            if (c3 > 0.69) carved = true;
          }
          if (!carved) {
            let mat: u8 = MAT_STONE;
            if (y == h && h >= seaLevel) {
              mat = MAT_GRASS;
            } else if (y >= h - 2 && h >= seaLevel) {
              mat = MAT_DIRT;
            }
            setVoxel(x, y, z, mat);
          }
        } else if (y <= seaLevel) {
          setVoxel(x, y, z, MAT_WATER);
        }
      }
    }
  }

  // Add stepped stone arch bridge and glow crystals for strong AO corner contrast
  for (let x: i32 = 20; x <= 44; x++) {
    const dx = <f32>(x - 32);
    const archTop: i32 = 34;
    const archUnder: i32 = <i32>(25.0 + 6.0 * Mathf.max(0.0, 1.0 - (dx * dx) / 144.0));
    for (let z: i32 = 29; z <= 34; z++) {
      for (let y: i32 = 16; y <= archTop; y++) {
        if (y >= archUnder || x <= 22 || x >= 42) {
          setVoxel(x, y, z, MAT_STONE);
        } else {
          setVoxel(x, y, z, MAT_AIR);
        }
      }
      if (z == 29 || z == 34) {
        if ((x & 3) == 0) {
          setVoxel(x, archTop + 1, z, MAT_STONE);
          setVoxel(x, archTop + 2, z, MAT_GLOW);
        }
      }
    }
  }

  // Place deterministic trees on grassy ridges outside the bridge
  for (let z: i32 = 8; z < 56; z += 11) {
    for (let x: i32 = 8; x < 56; x += 11) {
      if (x >= 18 && x <= 46 && z >= 26 && z <= 37) continue;
      if (hashInt3(x, 1, z, seed + 303) > 0.42) {
        for (let y: i32 = 48; y >= seaLevel + 2; y--) {
          if (getVoxel(x, y, z) == MAT_GRASS) {
            placeTree(x, y + 1, z, 4 + ((x + z) & 1));
            break;
          }
        }
      }
    }
  }
}
