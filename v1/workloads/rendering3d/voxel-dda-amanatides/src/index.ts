import "./abort";
import {
  MAT_AIR,
  MAT_STONE,
  buildVoxelWorld,
  clearVoxelWorld,
  setVoxel,
} from "./voxel";
import {
  traceVoxelDDA,
  hitValid,
  hitX,
  hitY,
  hitZ,
  hitMat,
  hitAxis,
  hitSign,
} from "./dda";
import { computeVoxelFaceAO } from "./ao";
import {
  IMG_BYTES,
  FB_PTR,
  lastHits,
  lastAoSum,
  renderVoxelScene,
} from "./render";

@inline
function fnv1a64U64(h: u64, v: u64): u64 {
  let acc = h;
  for (let s: u32 = 0; s < 64; s += 8) {
    acc ^= (v >> s) & 0xff;
    acc *= 0x100000001b3;
  }
  return acc;
}

function verifyGolden(): bool {
  clearVoxelWorld();

  // 1. Empty air ray must miss
  if (traceVoxelDDA(32.5, 32.5, -5.0, 0.0, 0.0, 1.0, 128, true)) {
    return false;
  }

  // 2. Single stone voxel at (10, 10, 10) hit from -Z face
  setVoxel(10, 10, 10, MAT_STONE);
  if (!traceVoxelDDA(10.5, 10.5, 2.0, 0.0, 0.0, 1.0, 64, true)) {
    return false;
  }
  if (!hitValid || hitX != 10 || hitY != 10 || hitZ != 10 || hitMat != MAT_STONE || hitAxis != 2 || hitSign != -1) {
    return false;
  }

  // 3. Open face has max AO (1.0)
  const aoOpen = computeVoxelFaceAO(10, 10, 10, 1, 1, 0.5, 0.5);
  if (Mathf.abs(aoOpen - 1.0) > 1e-4) return false;

  // 4. Concave corner: place two adjacent occluders on +Y air plane of (10, 10, 10)
  setVoxel(9, 11, 10, MAT_STONE);
  setVoxel(10, 11, 9, MAT_STONE);
  // At corner (u=0, v=0), both side1 and side2 are occupied -> vertexAO=0 -> 0.28
  const aoCorner = computeVoxelFaceAO(10, 10, 10, 1, 1, 0.0, 0.0);
  if (Mathf.abs(aoCorner - 0.28) > 1e-4) return false;

  // Clean up test voxels
  setVoxel(10, 10, 10, MAT_AIR);
  setVoxel(9, 11, 10, MAT_AIR);
  setVoxel(10, 11, 9, MAT_AIR);

  return true;
}

export function benchmark(): u64 {
  if (!verifyGolden()) {
    return 0xdead0001;
  }

  let h: u64 = 14695981039346656037;
  buildVoxelWorld(0x20261218);

  // Camera 1: elevated wide diorama view overlooking arch bridge, lake, and cliffs
  renderVoxelScene(-6.0, 48.0, -4.0, 32.0, 22.0, 32.0);
  h = fnv1a64U64(h, <u64>lastHits);
  h = fnv1a64U64(h, lastAoSum);
  for (let i: i32 = 0; i < IMG_BYTES; i += 4) {
    h = fnv1a64U64(h, <u64>load<u32>(FB_PTR + <usize>i));
  }

  // Camera 2: low-angle view under stone arch bridge & cave overhang
  renderVoxelScene(14.0, 21.0, 16.0, 36.0, 24.0, 36.0);
  h = fnv1a64U64(h, <u64>lastHits);
  h = fnv1a64U64(h, lastAoSum);
  for (let i: i32 = 0; i < IMG_BYTES; i += 4) {
    h = fnv1a64U64(h, <u64>load<u32>(FB_PTR + <usize>i));
  }

  return h;
}
