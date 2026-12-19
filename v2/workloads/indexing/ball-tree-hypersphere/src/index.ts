import "./abort";
import {
  buildBallTree,
  getNodeRadius,
  getResultDistSq,
  getResultId,
  numNodes,
  queryBallTreeKNN,
  resetStats,
  statDistEvals,
  statLeavesVisited,
  statNodesVisited,
  statPruned,
} from "./ball_tree";
import { DIMS, distSqSIMD, NUM_POINTS, NUM_QUERIES, POINTS_BUF, QUERIES_BUF } from "./metric";

const BF_DIST: usize = memory.data(16 * 4);

@inline
function fnv1a64(h: u64, v: u64): u64 {
  let x = h;
  let w = v;
  for (let i = 0; i < 8; i++) {
    x = (x ^ (w & 0xff)) * 1099511628211;
    w >>= 8;
  }
  return x;
}

function generateClusteredDataset(): void {
  // 32 cluster centers in 16D + anisotropic perturbations
  let rng: u32 = 0xCAFEBABE;
  for (let i = 0; i < NUM_POINTS; i++) {
    const cluster = i & 31;
    const basePtr = POINTS_BUF + <usize>(i * DIMS * 4);
    for (let d = 0; d < DIMS; d++) {
      rng ^= rng << 13;
      rng ^= rng >> 17;
      rng ^= rng << 5;
      const center = <f32>(((cluster * 7 + d * 13) % 29) - 14) * 0.45;
      const offset = (<f32>(<i32>(rng & 0x3ff) - 512)) * (1.0 / 2048.0);
      store<f32>(basePtr + <usize>(d * 4), center + offset);
    }
  }

  for (let q = 0; q < NUM_QUERIES; q++) {
    const cluster = (q * 5) & 31;
    const qPtr = QUERIES_BUF + <usize>(q * DIMS * 4);
    for (let d = 0; d < DIMS; d++) {
      rng ^= rng << 13;
      rng ^= rng >> 17;
      rng ^= rng << 5;
      const center = <f32>(((cluster * 7 + d * 13) % 29) - 14) * 0.45;
      const offset = (<f32>(<i32>(rng & 0x3ff) - 512)) * (1.0 / 1024.0);
      store<f32>(qPtr + <usize>(d * 4), center + offset);
    }
  }
}

function bruteForceTopK(qPtr: usize, k: i32): void {
  for (let i = 0; i < k; i++) store<f32>(BF_DIST + <usize>(i * 4), 1e30);
  for (let i = 0; i < NUM_POINTS; i++) {
    const d2 = distSqSIMD(qPtr, POINTS_BUF + <usize>(i * DIMS * 4));
    if (d2 < load<f32>(BF_DIST + <usize>((k - 1) * 4))) {
      let j = k - 1;
      while (j > 0 && load<f32>(BF_DIST + <usize>((j - 1) * 4)) > d2) {
        store<f32>(BF_DIST + <usize>(j * 4), load<f32>(BF_DIST + <usize>((j - 1) * 4)));
        j--;
      }
      store<f32>(BF_DIST + <usize>(j * 4), d2);
    }
  }
}

export function benchmark(): u64 {
  generateClusteredDataset();
  resetStats();

  const root = buildBallTree(NUM_POINTS);
  const k = 8;

  let hash: u64 = 14695981039346656037;
  hash = fnv1a64(hash, <u64>numNodes);
  for (let n = 0; n < numNodes; n++) {
    hash = fnv1a64(hash, <u64>reinterpret<u32>(getNodeRadius(n)));
  }

  for (let q = 0; q < NUM_QUERIES; q++) {
    const qPtr = QUERIES_BUF + <usize>(q * DIMS * 4);
    const found = queryBallTreeKNN(root, qPtr, k);
    if (found != k) return 0xBAD0000000000001;

    // Cross-verify exact top-K against brute force on first 16 queries
    if (q < 16) {
      bruteForceTopK(qPtr, k);
      for (let r = 0; r < k; r++) {
        const diff = Mathf.abs(getResultDistSq(r) - load<f32>(BF_DIST + <usize>(r * 4)));
        if (diff > 1e-4) {
          return 0xBAD0000000000002 | (<u64>q << 8) | <u64>r;
        }
      }
    }

    for (let r = 0; r < k; r++) {
      hash = fnv1a64(hash, <u64>getResultId(r));
      hash = fnv1a64(hash, <u64>reinterpret<u32>(getResultDistSq(r)));
    }
  }

  hash = fnv1a64(hash, <u64>statNodesVisited);
  hash = fnv1a64(hash, <u64>statLeavesVisited);
  hash = fnv1a64(hash, <u64>statPruned);
  hash = fnv1a64(hash, <u64>statDistEvals);
  return hash;
}
