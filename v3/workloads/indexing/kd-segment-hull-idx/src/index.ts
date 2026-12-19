import "./abort";
import { NUM_PT_QUERIES, NUM_WIN_QUERIES, COORD_MAX } from "./types";
import {
  resetAndGenerateRects,
  buildKdSegmentTree,
  queryPointStab,
  queryWindowIntersect,
  brutePointStabHash,
  nodeCount,
  packCount,
} from "./kd_segtree";

@inline
function fnvMix(h: u64, v: u64): u64 {
  return (h ^ v) * 0x100000001b3;
}

export function benchmark(): u64 {
  resetAndGenerateRects();
  const root = buildKdSegmentTree();

  let h: u64 = 0xcbf29ce484222325;
  h = fnvMix(h, <u64>nodeCount);
  h = fnvMix(h, <u64>packCount);

  let rng: u64 = 0x5345475F51554552;
  let mismatches: u64 = 0;

  for (let i: i32 = 0; i < NUM_PT_QUERIES; i++) {
    rng += 0x9e3779b97f4a7c15;
    let z = rng;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    const r = z ^ (z >> 31);

    const qx = <i32>(r % <u64>COORD_MAX);
    const qy = <i32>((r >> 20) % <u64>COORD_MAX);
    const res = queryPointStab(root, qx, qy);
    if ((i & 15) == 0) {
      if (res != brutePointStabHash(qx, qy)) {
        mismatches++;
      }
    }
    h = fnvMix(h, res);
  }

  for (let i: i32 = 0; i < NUM_WIN_QUERIES; i++) {
    rng += 0x9e3779b97f4a7c15;
    let z = rng;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    const r = z ^ (z >> 31);

    const wx0 = <i32>(r % <u64>(COORD_MAX - 8000));
    const wy0 = <i32>((r >> 18) % <u64>(COORD_MAX - 8000));
    const wx1 = wx0 + <i32>((r >> 36) % 7000) + 250;
    const wy1 = wy0 + <i32>((r >> 48) % 7000) + 250;
    h = fnvMix(h, queryWindowIntersect(root, wx0, wy0, wx1, wy1));
  }

  return h ^ (mismatches << 56);
}
