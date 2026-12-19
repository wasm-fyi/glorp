import {
  NUM_POINTS,
  DIM,
  NUM_TREES,
  MAX_NODES_PER_TREE,
  LEAF_SIZE,
  TOP_VARIANCE_K,
  NUM_QUERIES,
  TOP_K,
  MAX_CHECKS,
} from "./types";
import { simdNormSq16, simdL2Sq16, simdPermute16Digest } from "./simd_dist";
import {
  heapReset,
  heapPush,
  heapPop,
  poppedDist,
  poppedTree,
  poppedNode,
} from "./bbf_heap";

// 16D base vectors (u8 in [0..127], 16-byte aligned rows) + precomputed normSq
export const POINTS = memory.data(NUM_POINTS * DIM);
export const POINT_NORMSQ = memory.data(NUM_POINTS * 4);
export const QUERIES = memory.data(NUM_QUERIES * DIM);
export const QUERY_NORMSQ = memory.data(NUM_QUERIES * 4);

const DIGEST_PERM = memory.data(16);
const DIGEST_WT = memory.data(16);

// Per-tree permutation of point IDs
const TREE_PIDS = memory.data(NUM_TREES * NUM_POINTS * 4);

// Node storage across 4 trees (flattened: treeId * MAX_NODES_PER_TREE + nid)
const TOTAL_NODES = NUM_TREES * MAX_NODES_PER_TREE;
const NODE_DIM = memory.data(TOTAL_NODES * 4);    // split dim (-1 for leaf)
const NODE_SPLIT = memory.data(TOTAL_NODES * 4);  // split threshold
const NODE_LEFT = memory.data(TOTAL_NODES * 4);   // left child nid (or leaf start)
const NODE_RIGHT = memory.data(TOTAL_NODES * 4);  // right child nid (or leaf len)
const TREE_NODE_CNT = memory.data(NUM_TREES * 4);

// Scratch for variance computation & top-5 selection
const DIM_MEAN = memory.data(DIM * 8);
const DIM_VAR = memory.data(DIM * 8);
const TOP_DIMS = memory.data(TOP_VARIANCE_K * 4);
const VAL_SCRATCH = memory.data(NUM_POINTS * 4);

// Search state
const VISITED_EPOCH = memory.data(NUM_POINTS * 4);
const TOPK_ID = memory.data(TOP_K * 4);
const TOPK_DIST = memory.data(TOP_K * 4);
const EXACT_ID = memory.data(TOP_K * 4);
const EXACT_DIST = memory.data(TOP_K * 4);

let rngState: u64 = 0;

@inline
function nextRng(): u64 {
  rngState += 0x9e3779b97f4a7c15;
  let z = rngState;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

export function resetAndGenerateDataset(): void {
  rngState = 0x464C414E4E5F4B44;
  memory.fill(VISITED_EPOCH, 0, <usize>NUM_POINTS * 4);
  memory.fill(TREE_NODE_CNT, 0, <usize>NUM_TREES * 4);

  for (let d: i32 = 0; d < DIM; d++) {
    store<u8>(DIGEST_PERM + <usize>d, <u8>((d * 7 + 3) & 15));
    store<i8>(DIGEST_WT + <usize>d, <i8>(((d * 5 + 3) % 61) + 1));
  }

  // Generate 16 cluster centers in [20..107] and sample 1024 clustered points in [0..127]
  const centers = VAL_SCRATCH; // reuse temporarily (16 * 16 = 256 bytes)
  for (let c: i32 = 0; c < 16; c++) {
    for (let d: i32 = 0; d < DIM; d++) {
      store<u8>(centers + <usize>(c * DIM + d), <u8>(24 + <i32>(nextRng() % 80)));
    }
  }

  for (let i: i32 = 0; i < NUM_POINTS; i++) {
    const c = i & 15;
    const rowPtr = POINTS + <usize>i * DIM;
    for (let d: i32 = 0; d < DIM; d++) {
      const centerVal = <i32>load<u8>(centers + <usize>(c * DIM + d));
      const jitter = <i32>(nextRng() % 33) - 16;
      let v = centerVal + jitter;
      if (v < 0) v = 0;
      if (v > 127) v = 127;
      store<u8>(rowPtr + <usize>d, <u8>v);
    }
    store<i32>(POINT_NORMSQ + <usize>i * 4, simdNormSq16(rowPtr));
  }

  for (let q: i32 = 0; q < NUM_QUERIES; q++) {
    const c = (q * 5 + 3) & 15;
    const rowPtr = QUERIES + <usize>q * DIM;
    for (let d: i32 = 0; d < DIM; d++) {
      const centerVal = <i32>load<u8>(centers + <usize>(c * DIM + d));
      const jitter = <i32>(nextRng() % 37) - 18;
      let v = centerVal + jitter;
      if (v < 0) v = 0;
      if (v > 127) v = 127;
      store<u8>(rowPtr + <usize>d, <u8>v);
    }
    store<i32>(QUERY_NORMSQ + <usize>q * 4, simdNormSq16(rowPtr));
  }
}

function chooseTopVarianceDim(treeId: i32, lo: i32, hi: i32): i32 {
  const n = hi - lo;
  const pidBase = TREE_PIDS + <usize>treeId * NUM_POINTS * 4;

  for (let d: i32 = 0; d < DIM; d++) {
    store<i64>(DIM_MEAN + <usize>d * 8, 0);
    store<i64>(DIM_VAR + <usize>d * 8, 0);
  }

  for (let idx = lo; idx < hi; idx++) {
    const pid = load<i32>(pidBase + <usize>idx * 4);
    const pPtr = POINTS + <usize>pid * DIM;
    for (let d: i32 = 0; d < DIM; d++) {
      const v = <i64>load<u8>(pPtr + <usize>d);
      store<i64>(DIM_MEAN + <usize>d * 8, load<i64>(DIM_MEAN + <usize>d * 8) + v);
    }
  }

  for (let d: i32 = 0; d < DIM; d++) {
    const sum = load<i64>(DIM_MEAN + <usize>d * 8);
    store<i64>(DIM_MEAN + <usize>d * 8, sum / <i64>n);
  }

  for (let idx = lo; idx < hi; idx++) {
    const pid = load<i32>(pidBase + <usize>idx * 4);
    const pPtr = POINTS + <usize>pid * DIM;
    for (let d: i32 = 0; d < DIM; d++) {
      const v = <i64>load<u8>(pPtr + <usize>d);
      const diff = v - load<i64>(DIM_MEAN + <usize>d * 8);
      store<i64>(DIM_VAR + <usize>d * 8, load<i64>(DIM_VAR + <usize>d * 8) + diff * diff);
    }
  }

  // Select top-5 highest-variance dimensions
  let usedMask: i32 = 0;
  for (let k: i32 = 0; k < TOP_VARIANCE_K; k++) {
    let bestDim: i32 = 0;
    let bestVar: i64 = -1;
    for (let d: i32 = 0; d < DIM; d++) {
      if ((usedMask & (1 << d)) != 0) continue;
      const v = load<i64>(DIM_VAR + <usize>d * 8);
      if (v > bestVar) {
        bestVar = v;
        bestDim = d;
      }
    }
    usedMask |= 1 << bestDim;
    store<i32>(TOP_DIMS + <usize>k * 4, bestDim);
  }

  const pick = <i32>(nextRng() % <u64>TOP_VARIANCE_K);
  return load<i32>(TOP_DIMS + <usize>pick * 4);
}

function findMedianSplit(treeId: i32, lo: i32, hi: i32, dim: i32): i32 {
  const n = hi - lo;
  const pidBase = TREE_PIDS + <usize>treeId * NUM_POINTS * 4;
  for (let i: i32 = 0; i < n; i++) {
    const pid = load<i32>(pidBase + <usize>(lo + i) * 4);
    store<i32>(
      VAL_SCRATCH + <usize>i * 4,
      <i32>load<u8>(POINTS + <usize>pid * DIM + <usize>dim)
    );
  }
  // Insertion sort on small/medium slices (n <= 1024)
  for (let i: i32 = 1; i < n; i++) {
    const key = load<i32>(VAL_SCRATCH + <usize>i * 4);
    let j = i - 1;
    while (j >= 0 && load<i32>(VAL_SCRATCH + <usize>j * 4) > key) {
      store<i32>(VAL_SCRATCH + <usize>(j + 1) * 4, load<i32>(VAL_SCRATCH + <usize>j * 4));
      j--;
    }
    store<i32>(VAL_SCRATCH + <usize>(j + 1) * 4, key);
  }
  return load<i32>(VAL_SCRATCH + <usize>(n >> 1) * 4);
}

function buildTreeNode(treeId: i32, lo: i32, hi: i32): i32 {
  const n = hi - lo;
  const curCnt = load<i32>(TREE_NODE_CNT + <usize>treeId * 4);
  if (curCnt >= MAX_NODES_PER_TREE) return -1;
  const nid = curCnt;
  store<i32>(TREE_NODE_CNT + <usize>treeId * 4, curCnt + 1);
  const gIdx = treeId * MAX_NODES_PER_TREE + nid;

  if (n <= LEAF_SIZE) {
    store<i32>(NODE_DIM + <usize>gIdx * 4, -1);
    store<i32>(NODE_SPLIT + <usize>gIdx * 4, 0);
    store<i32>(NODE_LEFT + <usize>gIdx * 4, lo);
    store<i32>(NODE_RIGHT + <usize>gIdx * 4, n);
    return nid;
  }

  const splitDim = chooseTopVarianceDim(treeId, lo, hi);
  const splitVal = findMedianSplit(treeId, lo, hi, splitDim);

  // Partition pids around splitVal, forcing balanced fallback if all equal
  const pidBase = TREE_PIDS + <usize>treeId * NUM_POINTS * 4;
  let i = lo;
  let j = hi - 1;
  while (i <= j) {
    while (i <= j) {
      const pid = load<i32>(pidBase + <usize>i * 4);
      const val = <i32>load<u8>(POINTS + <usize>pid * DIM + <usize>splitDim);
      if (val >= splitVal) break;
      i++;
    }
    while (i <= j) {
      const pid = load<i32>(pidBase + <usize>j * 4);
      const val = <i32>load<u8>(POINTS + <usize>pid * DIM + <usize>splitDim);
      if (val < splitVal) break;
      j--;
    }
    if (i < j) {
      const pi = load<i32>(pidBase + <usize>i * 4);
      const pj = load<i32>(pidBase + <usize>j * 4);
      store<i32>(pidBase + <usize>i * 4, pj);
      store<i32>(pidBase + <usize>j * 4, pi);
      i++;
      j--;
    } else {
      break;
    }
  }

  let mid = i;
  if (mid <= lo || mid >= hi) {
    mid = lo + (n >> 1);
  }

  store<i32>(NODE_DIM + <usize>gIdx * 4, splitDim);
  store<i32>(NODE_SPLIT + <usize>gIdx * 4, splitVal);
  const leftId = buildTreeNode(treeId, lo, mid);
  const rightId = buildTreeNode(treeId, mid, hi);
  store<i32>(NODE_LEFT + <usize>gIdx * 4, leftId);
  store<i32>(NODE_RIGHT + <usize>gIdx * 4, rightId);
  return nid;
}

export function buildForest(): u64 {
  let digest: u64 = 0xcbf29ce484222325;
  for (let t: i32 = 0; t < NUM_TREES; t++) {
    const pidBase = TREE_PIDS + <usize>t * NUM_POINTS * 4;
    for (let i: i32 = 0; i < NUM_POINTS; i++) {
      store<i32>(pidBase + <usize>i * 4, i);
    }
    buildTreeNode(t, 0, NUM_POINTS);
    digest = (digest ^ <u64>load<i32>(TREE_NODE_CNT + <usize>t * 4)) * 0x100000001b3;
  }
  return digest;
}

function insertCandidate(
  idsPtr: usize,
  distsPtr: usize,
  count: i32,
  pid: i32,
  dist: i32
): i32 {
  if (count < TOP_K) {
    let i = count;
    while (i > 0 && load<i32>(distsPtr + <usize>(i - 1) * 4) > dist) {
      store<i32>(distsPtr + <usize>i * 4, load<i32>(distsPtr + <usize>(i - 1) * 4));
      store<i32>(idsPtr + <usize>i * 4, load<i32>(idsPtr + <usize>(i - 1) * 4));
      i--;
    }
    store<i32>(distsPtr + <usize>i * 4, dist);
    store<i32>(idsPtr + <usize>i * 4, pid);
    return count + 1;
  }
  if (dist >= load<i32>(distsPtr + <usize>(TOP_K - 1) * 4)) {
    return count;
  }
  let i = TOP_K - 1;
  while (i > 0 && load<i32>(distsPtr + <usize>(i - 1) * 4) > dist) {
    store<i32>(distsPtr + <usize>i * 4, load<i32>(distsPtr + <usize>(i - 1) * 4));
    store<i32>(idsPtr + <usize>i * 4, load<i32>(idsPtr + <usize>(i - 1) * 4));
    i--;
  }
  store<i32>(distsPtr + <usize>i * 4, dist);
  store<i32>(idsPtr + <usize>i * 4, pid);
  return TOP_K;
}

function descendToLeaf(
  treeId: i32,
  startNid: i32,
  qPtr: usize,
  qNormSq: i32,
  epoch: i32,
  topCount: i32,
  checks: i32
): i64 {
  let nid = startNid;
  let tc = topCount;
  let ck = checks;

  while (nid >= 0) {
    const gIdx = treeId * MAX_NODES_PER_TREE + nid;
    const splitDim = load<i32>(NODE_DIM + <usize>gIdx * 4);
    if (splitDim < 0) {
      const leafStart = load<i32>(NODE_LEFT + <usize>gIdx * 4);
      const leafLen = load<i32>(NODE_RIGHT + <usize>gIdx * 4);
      const pidBase = TREE_PIDS + <usize>treeId * NUM_POINTS * 4;
      for (let i: i32 = 0; i < leafLen; i++) {
        const pid = load<i32>(pidBase + <usize>(leafStart + i) * 4);
        if (load<i32>(VISITED_EPOCH + <usize>pid * 4) != epoch) {
          store<i32>(VISITED_EPOCH + <usize>pid * 4, epoch);
          const d = simdL2Sq16(
            POINTS + <usize>pid * DIM,
            qPtr,
            load<i32>(POINT_NORMSQ + <usize>pid * 4),
            qNormSq
          );
          tc = insertCandidate(TOPK_ID, TOPK_DIST, tc, pid, d);
          ck++;
        }
      }
      break;
    }

    const splitVal = load<i32>(NODE_SPLIT + <usize>gIdx * 4);
    const qVal = <i32>load<u8>(qPtr + <usize>splitDim);
    const diff = qVal - splitVal;
    const planeDist = diff * diff;
    const leftId = load<i32>(NODE_LEFT + <usize>gIdx * 4);
    const rightId = load<i32>(NODE_RIGHT + <usize>gIdx * 4);

    if (qVal < splitVal) {
      if (rightId >= 0) heapPush(planeDist, treeId, rightId);
      nid = leftId;
    } else {
      if (leftId >= 0) heapPush(planeDist, treeId, leftId);
      nid = rightId;
    }
  }
  return (<i64>tc << 32) | (<i64>ck & 0xFFFFFFFF);
}

export function runBbfQueries(): u64 {
  let h: u64 = 0xcbf29ce484222325;
  let totalChecks: u64 = 0;
  let totalRecall: u64 = 0;

  for (let qi: i32 = 0; qi < NUM_QUERIES; qi++) {
    const epoch = qi + 1;
    const qPtr = QUERIES + <usize>qi * DIM;
    const qNormSq = load<i32>(QUERY_NORMSQ + <usize>qi * 4);
    heapReset();

    let topCount: i32 = 0;
    let checks: i32 = 0;

    // Initial descent across all 4 randomized KD-trees
    for (let t: i32 = 0; t < NUM_TREES; t++) {
      const packed = descendToLeaf(t, 0, qPtr, qNormSq, epoch, topCount, checks);
      topCount = <i32>(packed >> 32);
      checks = <i32>(packed & 0xFFFFFFFF);
    }

    // Shared Best-Bin-First exploration across all trees
    while (checks < MAX_CHECKS && heapPop()) {
      if (
        topCount >= TOP_K &&
        poppedDist >= load<i32>(TOPK_DIST + <usize>(TOP_K - 1) * 4)
      ) {
        break;
      }
      const packed = descendToLeaf(
        poppedTree,
        poppedNode,
        qPtr,
        qNormSq,
        epoch,
        topCount,
        checks
      );
      topCount = <i32>(packed >> 32);
      checks = <i32>(packed & 0xFFFFFFFF);
    }

    totalChecks += <u64>checks;
    for (let k: i32 = 0; k < topCount; k++) {
      const pid = load<i32>(TOPK_ID + <usize>k * 4);
      const dist = load<i32>(TOPK_DIST + <usize>k * 4);
      h = (h ^ <u64>pid) * 0x100000001b3;
      h = (h ^ <u64>dist) * 0x100000001b3;
      const permScore = simdPermute16Digest(
        POINTS + <usize>pid * DIM,
        DIGEST_PERM,
        DIGEST_WT
      );
      h = (h ^ <u64>permScore) * 0x100000001b3;
    }

    // Exact ground-truth recall check every 4th query
    if ((qi & 3) == 0) {
      let exCnt: i32 = 0;
      for (let pid: i32 = 0; pid < NUM_POINTS; pid++) {
        const d = simdL2Sq16(
          POINTS + <usize>pid * DIM,
          qPtr,
          load<i32>(POINT_NORMSQ + <usize>pid * 4),
          qNormSq
        );
        exCnt = insertCandidate(EXACT_ID, EXACT_DIST, exCnt, pid, d);
      }
      for (let k: i32 = 0; k < topCount; k++) {
        const apid = load<i32>(TOPK_ID + <usize>k * 4);
        for (let m: i32 = 0; m < exCnt; m++) {
          if (apid == load<i32>(EXACT_ID + <usize>m * 4)) {
            totalRecall++;
            break;
          }
        }
      }
    }
  }

  h = (h ^ totalChecks) * 0x100000001b3;
  h = (h ^ totalRecall) * 0x100000001b3;
  return h;
}
