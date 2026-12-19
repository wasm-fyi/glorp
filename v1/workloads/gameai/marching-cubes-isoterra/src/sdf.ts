// 3D SDF density field generators for Marching Cubes voxel cave & KAT sphere/torus meshes.

export const CHUNK_N: i32 = 24;
export const SAMPLE_N: i32 = CHUNK_N + 1; // 25x25x25 corner samples
export const fieldBuf = new StaticArray<f32>(SAMPLE_N * SAMPLE_N * SAMPLE_N);

@inline
function hash3(ix: i32, iy: i32, iz: i32, seed: u32): f32 {
  let h: u32 = (<u32>ix * 374761393) ^ (<u32>iy * 668265263) ^ (<u32>iz * 2147483647) ^ seed;
  h = (h ^ (h >> 13)) * 1274126177;
  h = h ^ (h >> 16);
  return <f32>(h & 0xffff) / 65535.0;
}

@inline
function smoothstep(t: f32): f32 {
  return t * t * (3.0 - 2.0 * t);
}

@inline
function lerp(a: f32, b: f32, t: f32): f32 {
  return a + (b - a) * t;
}

function valueNoise3D(x: f32, y: f32, z: f32, seed: u32): f32 {
  const ix = <i32>Mathf.floor(x);
  const iy = <i32>Mathf.floor(y);
  const iz = <i32>Mathf.floor(z);
  const fx = smoothstep(x - <f32>ix);
  const fy = smoothstep(y - <f32>iy);
  const fz = smoothstep(z - <f32>iz);

  const c000 = hash3(ix, iy, iz, seed);
  const c100 = hash3(ix + 1, iy, iz, seed);
  const c010 = hash3(ix, iy + 1, iz, seed);
  const c110 = hash3(ix + 1, iy + 1, iz, seed);
  const c001 = hash3(ix, iy, iz + 1, seed);
  const c101 = hash3(ix + 1, iy, iz + 1, seed);
  const c011 = hash3(ix, iy + 1, iz + 1, seed);
  const c111 = hash3(ix + 1, iy + 1, iz + 1, seed);

  const x00 = lerp(c000, c100, fx);
  const x10 = lerp(c010, c110, fx);
  const x01 = lerp(c001, c101, fx);
  const x11 = lerp(c011, c111, fx);
  const y0 = lerp(x00, x10, fy);
  const y1 = lerp(x01, x11, fy);
  return lerp(y0, y1, fz) * 2.0 - 1.0;
}

function fbm3(x: f32, y: f32, z: f32, seed: u32): f32 {
  let sum: f32 = 0.0;
  let amp: f32 = 0.55;
  let freq: f32 = 1.0;
  for (let o: i32 = 0; o < 3; o++) {
    sum += amp * valueNoise3D(x * freq, y * freq, z * freq, seed + <u32>o * 1013);
    freq *= 2.03;
    amp *= 0.48;
  }
  return sum;
}

// Evaluates SDF density at world voxel coordinate (x, y, z): positive = solid, negative = air/cave.
export function evalSdf(mode: i32, x: f32, y: f32, z: f32, seed: u32): f32 {
  if (mode == 0) {
    // Unit-ish sphere centered at (12, 12, 12), radius 8.35 -> closed manifold KAT
    const dx = x - 12.0;
    const dy = y - 12.0;
    const dz = z - 12.0;
    return 8.35 - Mathf.sqrt(dx * dx + dy * dy + dz * dz);
  }

  // Keep chunk outer boundary air so caves form bounded island/subterranean shells
  const bx = Mathf.abs(x - 12.0) / 11.2;
  const by = Mathf.abs(y - 12.0) / 11.2;
  const bz = Mathf.abs(z - 12.0) / 11.2;
  const boxFalloff: f32 = 1.0 - Mathf.max(bx, Mathf.max(by, bz));
  if (boxFalloff < 0.0) {
    return boxFalloff * 2.0;
  }

  if (mode == 1) {
    // Gyroid cavern sponge + FBM warping
    const s: f32 = 0.34;
    const wx = x * s + <f32>(seed & 15) * 0.25;
    const wy = y * s;
    const wz = z * s;
    const g =
      Mathf.sin(wx) * Mathf.cos(wy) +
      Mathf.sin(wy) * Mathf.cos(wz) +
      Mathf.sin(wz) * Mathf.cos(wx);
    const warp = fbm3(x * 0.14, y * 0.14, z * 0.14, seed);
    return Mathf.min(boxFalloff * 2.5, 0.45 - Mathf.abs(g + warp * 0.55));
  }

  // Mode 2: Karst cave chamber with floor, ceiling, pillars, and FBM rock erosion
  const cx = (x - 12.0) * 0.18;
  const cz = (z - 12.0) * 0.18;
  const cyl: f32 = <f32>0.65 - Mathf.sqrt(cx * cx + cz * cz);
  const strata: f32 = <f32>0.28 * Mathf.sin(y * <f32>0.45);
  const rock: f32 = fbm3(x * <f32>0.16, y * <f32>0.16, z * <f32>0.16, seed);
  return Mathf.min(boxFalloff * <f32>2.5, cyl + strata + rock * <f32>0.75);
}

export function sampleChunkSdf(mode: i32, seed: u32): void {
  for (let z: i32 = 0; z < SAMPLE_N; z++) {
    for (let y: i32 = 0; y < SAMPLE_N; y++) {
      const rowBase = (z * SAMPLE_N + y) * SAMPLE_N;
      for (let x: i32 = 0; x < SAMPLE_N; x++) {
        unchecked(
          (fieldBuf[rowBase + x] = evalSdf(mode, <f32>x, <f32>y, <f32>z, seed))
        );
      }
    }
  }
}

@inline
export function sampleAt(x: i32, y: i32, z: i32): f32 {
  return unchecked(fieldBuf[(z * SAMPLE_N + y) * SAMPLE_N + x]);
}
