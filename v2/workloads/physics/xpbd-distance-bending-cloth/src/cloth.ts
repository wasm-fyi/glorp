export const GRID_N: i32 = 32;
export const NUM_VERTS: i32 = GRID_N * GRID_N; // 1024
export const SPACING: f32 = 0.12;

// SoA particle buffers (4096 bytes each)
export const POS_X: usize = memory.data(NUM_VERTS * 4);
export const POS_Y: usize = memory.data(NUM_VERTS * 4);
export const POS_Z: usize = memory.data(NUM_VERTS * 4);
export const PREV_X: usize = memory.data(NUM_VERTS * 4);
export const PREV_Y: usize = memory.data(NUM_VERTS * 4);
export const PREV_Z: usize = memory.data(NUM_VERTS * 4);
export const VEL_X: usize = memory.data(NUM_VERTS * 4);
export const VEL_Y: usize = memory.data(NUM_VERTS * 4);
export const VEL_Z: usize = memory.data(NUM_VERTS * 4);
export const INV_MASS: usize = memory.data(NUM_VERTS * 4);

// Graph-colored distance constraint batches:
// Max distance constraints:
//   Warp (horizontal): 32 * 31 = 992 (2 colors, each ~496 -> pad to 512)
//   Weft (vertical):   31 * 32 = 992 (2 colors, each ~496 -> pad to 512)
//   Shear diag:        2 * 31 * 31 = 1922 (4 colors, each ~484 -> pad to 512)
// Total 8 colors * 512 = 4096 slots max (each slot padded to multiple of 4)
export const NUM_DIST_COLORS: i32 = 8;
export const DIST_BATCH_CAP: i32 = 512;
export const TOTAL_DIST_SLOTS: i32 = NUM_DIST_COLORS * DIST_BATCH_CAP;

export const DIST_I0: usize = memory.data(TOTAL_DIST_SLOTS * 4);
export const DIST_I1: usize = memory.data(TOTAL_DIST_SLOTS * 4);
export const DIST_REST: usize = memory.data(TOTAL_DIST_SLOTS * 4);
export const DIST_ALPHA: usize = memory.data(TOTAL_DIST_SLOTS * 4);
export const DIST_LAMBDA: usize = memory.data(TOTAL_DIST_SLOTS * 4);
export const DIST_COLOR_CNT: usize = memory.data(NUM_DIST_COLORS * 4);

// Graph-colored dihedral bending constraints:
// Interior horizontal edges: 30 * 31 = 930 (4 colors by (r%2)*2 + (c%2))
// Interior vertical edges:   31 * 30 = 930 (4 colors by (r%2)*2 + (c%2))
// Total 8 bending colors * 256 cap = 2048 slots
export const NUM_BEND_COLORS: i32 = 8;
export const BEND_BATCH_CAP: i32 = 256;
export const TOTAL_BEND_SLOTS: i32 = NUM_BEND_COLORS * BEND_BATCH_CAP;

export const BEND_P0: usize = memory.data(TOTAL_BEND_SLOTS * 4);
export const BEND_P1: usize = memory.data(TOTAL_BEND_SLOTS * 4);
export const BEND_P2: usize = memory.data(TOTAL_BEND_SLOTS * 4);
export const BEND_P3: usize = memory.data(TOTAL_BEND_SLOTS * 4);
export const BEND_REST_ANGLE: usize = memory.data(TOTAL_BEND_SLOTS * 4);
export const BEND_ALPHA: usize = memory.data(TOTAL_BEND_SLOTS * 4);
export const BEND_LAMBDA: usize = memory.data(TOTAL_BEND_SLOTS * 4);
export const BEND_COLOR_CNT: usize = memory.data(NUM_BEND_COLORS * 4);

@inline
function vIdx(r: i32, c: i32): i32 {
  return r * GRID_N + c;
}

function pushDist(color: i32, i0: i32, i1: i32, rest: f32, compliance: f32): void {
  const cnt = load<i32>(DIST_COLOR_CNT + (<usize>color << 2));
  const slot = color * DIST_BATCH_CAP + cnt;
  const off = <usize>slot << 2;
  store<i32>(DIST_I0 + off, i0);
  store<i32>(DIST_I1 + off, i1);
  store<f32>(DIST_REST + off, rest);
  store<f32>(DIST_ALPHA + off, compliance);
  store<f32>(DIST_LAMBDA + off, 0.0);
  store<i32>(DIST_COLOR_CNT + (<usize>color << 2), cnt + 1);
}

function pushBend(color: i32, p0: i32, p1: i32, p2: i32, p3: i32, compliance: f32): void {
  const cnt = load<i32>(BEND_COLOR_CNT + (<usize>color << 2));
  const slot = color * BEND_BATCH_CAP + cnt;
  const off = <usize>slot << 2;
  store<i32>(BEND_P0 + off, p0);
  store<i32>(BEND_P1 + off, p1);
  store<i32>(BEND_P2 + off, p2);
  store<i32>(BEND_P3 + off, p3);
  store<f32>(BEND_REST_ANGLE + off, 0.0); // flat rest sheet
  store<f32>(BEND_ALPHA + off, compliance);
  store<f32>(BEND_LAMBDA + off, 0.0);
  store<i32>(BEND_COLOR_CNT + (<usize>color << 2), cnt + 1);
}

export function initCloth(): void {
  for (let c: i32 = 0; c < NUM_DIST_COLORS; c++) {
    store<i32>(DIST_COLOR_CNT + (<usize>c << 2), 0);
  }
  for (let c: i32 = 0; c < NUM_BEND_COLORS; c++) {
    store<i32>(BEND_COLOR_CNT + (<usize>c << 2), 0);
  }

  // Initialize horizontal hanging cloth sheet slightly tilted above collision sphere
  const halfW: f32 = <f32>(GRID_N - 1) * SPACING * 0.5;
  for (let r: i32 = 0; r < GRID_N; r++) {
    for (let c: i32 = 0; c < GRID_N; c++) {
      const idx = vIdx(r, c);
      const off = <usize>idx << 2;
      const x = <f32>c * SPACING - halfW;
      const y = <f32>2.8 - <f32>r * SPACING * 0.12;
      const z = <f32>r * SPACING * 0.99 - halfW * 0.4;

      store<f32>(POS_X + off, x);
      store<f32>(POS_Y + off, y);
      store<f32>(POS_Z + off, z);
      store<f32>(PREV_X + off, x);
      store<f32>(PREV_Y + off, y);
      store<f32>(PREV_Z + off, z);
      store<f32>(VEL_X + off, 0.0);
      store<f32>(VEL_Y + off, 0.0);
      store<f32>(VEL_Z + off, 0.0);

      // Pin top edge corners and two intermediate grommets (row 0, c in {0, 10, 21, 31})
      const pinned = r == 0 && (c == 0 || c == 10 || c == 21 || c == 31);
      store<f32>(INV_MASS + off, pinned ? 0.0 : 1.0 / 0.018);
    }
  }

  // Stiff warp & weft structural compliance (1e-6 m/N), softer shear compliance (8e-5)
  const warpAlpha: f32 = 1.2e-6;
  const weftAlpha: f32 = 1.5e-6;
  const shearAlpha: f32 = 8.0e-5;
  const diagRest: f32 = SPACING * Mathf.sqrt(2.0);

  // Colors 0, 1: horizontal warp edges (even/odd c)
  for (let r: i32 = 0; r < GRID_N; r++) {
    for (let c: i32 = 0; c < GRID_N - 1; c++) {
      pushDist(c & 1, vIdx(r, c), vIdx(r, c + 1), SPACING, warpAlpha);
    }
  }

  // Colors 2, 3: vertical weft edges (even/odd r)
  for (let r: i32 = 0; r < GRID_N - 1; r++) {
    for (let c: i32 = 0; c < GRID_N; c++) {
      pushDist(2 + (r & 1), vIdx(r, c), vIdx(r + 1, c), SPACING, weftAlpha);
    }
  }

  // Colors 4, 5: '/' diagonal shear (even/odd r)
  // Colors 6, 7: '\' diagonal shear (even/odd r)
  for (let r: i32 = 0; r < GRID_N - 1; r++) {
    for (let c: i32 = 0; c < GRID_N - 1; c++) {
      pushDist(4 + (r & 1), vIdx(r, c), vIdx(r + 1, c + 1), diagRest, shearAlpha);
      pushDist(6 + (r & 1), vIdx(r + 1, c), vIdx(r, c + 1), diagRest, shearAlpha);
    }
  }

  // Pad distance colors to multiples of 4 with dummy zero-invMass pairs for branchless SIMD128
  for (let col: i32 = 0; col < NUM_DIST_COLORS; col++) {
    let cnt = load<i32>(DIST_COLOR_CNT + (<usize>col << 2));
    while ((cnt & 3) != 0) {
      pushDist(col, 0, 0, SPACING, 1.0);
      cnt++;
    }
  }

  // Dihedral bending constraints across interior edges (4-color checkerboard)
  const bendAlpha: f32 = 1.8e-3;
  // Horizontal interior edges (r in 1..GRID_N-2, c in 0..GRID_N-2): shared edge (r,c)-(r,c+1), wings (r-1,c) and (r+1,c+1)
  for (let r: i32 = 1; r < GRID_N - 1; r++) {
    for (let c: i32 = 0; c < GRID_N - 1; c++) {
      const color = ((r & 1) << 1) | (c & 1);
      pushBend(color, vIdx(r, c), vIdx(r, c + 1), vIdx(r - 1, c), vIdx(r + 1, c + 1), bendAlpha);
    }
  }
  // Vertical interior edges (r in 0..GRID_N-2, c in 1..GRID_N-2): shared edge (r,c)-(r+1,c), wings (r,c-1) and (r+1,c+1)
  for (let r: i32 = 0; r < GRID_N - 1; r++) {
    for (let c: i32 = 1; c < GRID_N - 1; c++) {
      const color = 4 + (((r & 1) << 1) | (c & 1));
      pushBend(color, vIdx(r, c), vIdx(r + 1, c), vIdx(r, c - 1), vIdx(r + 1, c + 1), bendAlpha);
    }
  }
}
