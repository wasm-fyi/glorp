import {
  ADJ_HEAD_PTR,
  ADJ_NBR_PTR,
  ADJ_REST_PTR,
  ADJ_STIFF_PTR,
  GRID_H,
  GRID_W,
  MASS_PTR,
  MAX_ADJ,
  NUM_VERTS,
  PINNED_PTR,
  POS_CURR_PTR,
  POS_NEXT_PTR,
  POS_OLD_PTR,
  POS_PREV_PTR,
  VEL_PTR,
  storeV,
} from "./arena";

// Temporary edge staging arrays before CSR compaction
const TMP_DEG_PTR: usize = memory.data(NUM_VERTS * 4);
const TMP_NBR_PTR: usize = memory.data(NUM_VERTS * 12 * 4);
const TMP_REST_PTR: usize = memory.data(NUM_VERTS * 12 * 4);
const TMP_STIFF_PTR: usize = memory.data(NUM_VERTS * 12 * 4);

function addDirectedSpring(u: i32, v: i32, stiff: f32): void {
  const ux = load<f32>(POS_CURR_PTR + <usize>(u << 4));
  const uy = load<f32>(POS_CURR_PTR + <usize>((u << 4) + 4));
  const uz = load<f32>(POS_CURR_PTR + <usize>((u << 4) + 8));
  const vx = load<f32>(POS_CURR_PTR + <usize>(v << 4));
  const vy = load<f32>(POS_CURR_PTR + <usize>((v << 4) + 4));
  const vz = load<f32>(POS_CURR_PTR + <usize>((v << 4) + 8));
  const dx = vx - ux;
  const dy = vy - uy;
  const dz = vz - uz;
  const rest = Mathf.sqrt(dx * dx + dy * dy + dz * dz);

  const deg = load<i32>(TMP_DEG_PTR + <usize>(u << 2));
  if (deg >= 12) return;
  const slot = u * 12 + deg;
  store<i32>(TMP_NBR_PTR + <usize>(slot << 2), v);
  store<f32>(TMP_REST_PTR + <usize>(slot << 2), rest);
  store<f32>(TMP_STIFF_PTR + <usize>(slot << 2), stiff);
  store<i32>(TMP_DEG_PTR + <usize>(u << 2), deg + 1);
}

function addUndirectedSpring(a: i32, b: i32, stiff: f32): void {
  addDirectedSpring(a, b, stiff);
  addDirectedSpring(b, a, stiff);
}

/**
 * Builds a 32x32 cloth mesh (mode=0: hanging curtain; mode=1: tabletop square drape)
 * and packs all structural, shear, and bending springs into CSR vertex adjacency.
 */
export function buildClothGraph(mode: i32): i32 {
  memory.fill(TMP_DEG_PTR, 0, <usize>(NUM_VERTS << 2));
  memory.fill(VEL_PTR, 0, <usize>(NUM_VERTS << 4));
  memory.fill(PINNED_PTR, 0, <usize>(NUM_VERTS << 2));

  const spacing: f32 = 0.085;
  for (let r: i32 = 0; r < GRID_H; r++) {
    for (let c: i32 = 0; c < GRID_W; c++) {
      const i = r * GRID_W + c;
      let px: f32 = (<f32>c - 0.5 * <f32>(GRID_W - 1)) * spacing;
      let py: f32 = 0.0;
      let pz: f32 = 0.0;

      if (mode == 0) {
        // Vertical hanging banner with slight pleated wave
        py = 2.6 - <f32>r * spacing;
        pz = 0.04 * Mathf.sin(0.35 * <f32>c);
        if (r == 0 && (c == 0 || c == 10 || c == 21 || c == GRID_W - 1)) {
          store<i32>(PINNED_PTR + <usize>(i << 2), 1);
        }
      } else {
        // Horizontal cloth suspended above sphere obstacle
        py = 1.15 + 0.02 * Mathf.cos(0.25 * <f32>c);
        pz = (<f32>r - 0.5 * <f32>(GRID_H - 1)) * spacing;
        if ((r == 0 || r == GRID_H - 1) && (c == 0 || c == GRID_W - 1)) {
          store<i32>(PINNED_PTR + <usize>(i << 2), 1);
        }
      }

      const v = f32x4(px, py, pz, 0.0);
      storeV(POS_CURR_PTR, i, v);
      storeV(POS_PREV_PTR, i, v);
      storeV(POS_NEXT_PTR, i, v);
      storeV(POS_OLD_PTR, i, v);
      store<f32>(MASS_PTR + <usize>(i << 2), 0.045);
    }
  }

  for (let r: i32 = 0; r < GRID_H; r++) {
    for (let c: i32 = 0; c < GRID_W; c++) {
      const i = r * GRID_W + c;
      if (c + 1 < GRID_W) addUndirectedSpring(i, r * GRID_W + (c + 1), 1600.0);
      if (r + 1 < GRID_H) addUndirectedSpring(i, (r + 1) * GRID_W + c, 1600.0);
      if (c + 1 < GRID_W && r + 1 < GRID_H) {
        addUndirectedSpring(i, (r + 1) * GRID_W + (c + 1), 650.0);
        addUndirectedSpring(r * GRID_W + (c + 1), (r + 1) * GRID_W + c, 650.0);
      }
      if (c + 2 < GRID_W) addUndirectedSpring(i, r * GRID_W + (c + 2), 180.0);
      if (r + 2 < GRID_H) addUndirectedSpring(i, (r + 2) * GRID_W + c, 180.0);
    }
  }

  // Compact into CSR
  let edgeOff: i32 = 0;
  for (let i: i32 = 0; i < NUM_VERTS; i++) {
    store<i32>(ADJ_HEAD_PTR + <usize>(i << 2), edgeOff);
    const deg = load<i32>(TMP_DEG_PTR + <usize>(i << 2));
    for (let e: i32 = 0; e < deg; e++) {
      const slot = i * 12 + e;
      store<i32>(ADJ_NBR_PTR + <usize>(edgeOff << 2), load<i32>(TMP_NBR_PTR + <usize>(slot << 2)));
      store<f32>(ADJ_REST_PTR + <usize>(edgeOff << 2), load<f32>(TMP_REST_PTR + <usize>(slot << 2)));
      store<f32>(ADJ_STIFF_PTR + <usize>(edgeOff << 2), load<f32>(TMP_STIFF_PTR + <usize>(slot << 2)));
      edgeOff++;
    }
  }
  store<i32>(ADJ_HEAD_PTR + <usize>(NUM_VERTS << 2), edgeOff);
  if (edgeOff > MAX_ADJ) unreachable();
  return edgeOff;
}
