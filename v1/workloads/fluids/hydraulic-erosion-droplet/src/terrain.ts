// Deterministic multi-octave procedural heightfield synthesizer for hydraulic erosion.

export const MAP_SIZE: i32 = 128;
export const MAP_CELLS: i32 = MAP_SIZE * MAP_SIZE;

// Static f32 terrain heightmap buffer (128 * 128 * 4 = 65536 bytes)
export const HEIGHTMAP_PTR: usize = memory.data(65536);

@inline
export function getHeight(idx: i32): f32 {
  return load<f32>(HEIGHTMAP_PTR + (<usize>idx << 2));
}

@inline
export function setHeight(idx: i32, val: f32): void {
  store<f32>(HEIGHTMAP_PTR + (<usize>idx << 2), val);
}

@inline
export function addHeight(idx: i32, delta: f32): void {
  const ptr = HEIGHTMAP_PTR + (<usize>idx << 2);
  store<f32>(ptr, load<f32>(ptr) + delta);
}

function hash2D(ix: i32, iy: i32, seed: u32): f32 {
  let h: u32 = <u32>ix * 374761393 + <u32>iy * 668265263 + seed * 1442695041;
  h = (h ^ (h >> 13)) * 1274126177;
  h = h ^ (h >> 16);
  return <f32>(h & 0x00ffffff) / <f32>16777216.0;
}

@inline
function smoothstep(t: f32): f32 {
  return t * t * (3.0 - 2.0 * t);
}

function valueNoise(x: f32, y: f32, seed: u32): f32 {
  const ix: i32 = <i32>Mathf.floor(x);
  const iy: i32 = <i32>Mathf.floor(y);
  const fx: f32 = smoothstep(x - <f32>ix);
  const fy: f32 = smoothstep(y - <f32>iy);

  const v00 = hash2D(ix, iy, seed);
  const v10 = hash2D(ix + 1, iy, seed);
  const v01 = hash2D(ix, iy + 1, seed);
  const v11 = hash2D(ix + 1, iy + 1, seed);

  const vx0 = v00 + (v10 - v00) * fx;
  const vx1 = v01 + (v11 - v01) * fx;
  return vx0 + (vx1 - vx0) * fy;
}

export function generateTerrain(): void {
  const half: f32 = <f32>(MAP_SIZE - 1) * 0.5;
  let minH: f32 = 1e9;
  let maxH: f32 = -1e9;

  for (let y: i32 = 0; y < MAP_SIZE; y++) {
    const dy: f32 = (<f32>y - half) / half;
    for (let x: i32 = 0; x < MAP_SIZE; x++) {
      const dx: f32 = (<f32>x - half) / half;

      // Multi-octave ridged fBm + central mountain massif + coastal slopes
      let amp: f32 = 1.0;
      let freq: f32 = 0.032;
      let n: f32 = 0.0;
      for (let oct: i32 = 0; oct < 5; oct++) {
        const v = valueNoise(<f32>x * freq, <f32>y * freq, <u32>(0x9e3779b9 + oct * 1013));
        const ridge: f32 = 1.0 - Mathf.abs(v * 2.0 - 1.0);
        n += ridge * ridge * amp;
        freq *= 2.07;
        amp *= 0.48;
      }

      const r2: f32 = dx * dx + dy * dy;
      const dome: f32 = Mathf.max(0.0, 1.0 - 0.68 * r2);
      const h: f32 = n * 0.55 + dome * 0.65;
      if (h < minH) minH = h;
      if (h > maxH) maxH = h;
      setHeight(y * MAP_SIZE + x, h);
    }
  }

  const invSpan: f32 = 1.0 / Mathf.max(maxH - minH, 1e-6);
  for (let i: i32 = 0; i < MAP_CELLS; i++) {
    setHeight(i, (getHeight(i) - minH) * invSpan);
  }
}
