import {
  accumPointSIMD,
  DIMS,
  distSqSIMD,
  NUM_POINTS,
  POINTS_BUF,
  scalePointSIMD,
} from "./metric";

export const LEAF_SIZE: i32 = 16;
export const MAX_NODES: i32 = 2048;
export const MAX_K: i32 = 16;

// Node storage:
//   centroid[node * 16] (f32)
//   radius[node] (f32)
//   leftChild[node] (i32, -1 for leaf)
//   rightChild[node] (i32, -1 for leaf)
//   lo[node] (i32)
//   hi[node] (i32)
const NODE_CENTROIDS: usize = memory.data(MAX_NODES * DIMS * 4);
const NODE_RADIUS: usize = memory.data(MAX_NODES * 4);
const NODE_LEFT: usize = memory.data(MAX_NODES * 4);
const NODE_RIGHT: usize = memory.data(MAX_NODES * 4);
const NODE_LO: usize = memory.data(MAX_NODES * 4);
const NODE_HI: usize = memory.data(MAX_NODES * 4);

const PERM_IDX: usize = memory.data(NUM_POINTS * 4);

// kNN max-heap buffers
const HEAP_DIST: usize = memory.data(MAX_K * 4);
const HEAP_ID: usize = memory.data(MAX_K * 4);

export let numNodes: i32 = 0;
export let statNodesVisited: i32 = 0;
export let statLeavesVisited: i32 = 0;
export let statPruned: i32 = 0;
export let statDistEvals: i32 = 0;

@inline
function ptPtr(pointId: i32): usize {
  return POINTS_BUF + <usize>(pointId * DIMS * 4);
}

@inline
function centroidPtr(nodeId: i32): usize {
  return NODE_CENTROIDS + <usize>(nodeId * DIMS * 4);
}

@inline
function getPerm(idx: i32): i32 {
  return load<i32>(PERM_IDX + <usize>(idx * 4));
}

@inline
function setPerm(idx: i32, val: i32): void {
  store<i32>(PERM_IDX + <usize>(idx * 4), val);
}

function buildSubtree(lo: i32, hi: i32): i32 {
  const nodeId = numNodes++;
  store<i32>(NODE_LO + <usize>(nodeId * 4), lo);
  store<i32>(NODE_HI + <usize>(nodeId * 4), hi);

  const cPtr = centroidPtr(nodeId);
  memory.fill(cPtr, 0, <usize>(DIMS * 4));
  const count = hi - lo;
  for (let i = lo; i < hi; i++) {
    accumPointSIMD(cPtr, ptPtr(getPerm(i)));
  }
  scalePointSIMD(cPtr, <f32>1.0 / <f32>count);

  let maxD2: f32 = 0.0;
  let farFromCentroid = lo;
  for (let i = lo; i < hi; i++) {
    const d2 = distSqSIMD(cPtr, ptPtr(getPerm(i)));
    if (d2 > maxD2) {
      maxD2 = d2;
      farFromCentroid = i;
    }
  }
  const radius = Mathf.sqrt(maxD2);
  store<f32>(NODE_RADIUS + <usize>(nodeId * 4), radius);

  if (count <= LEAF_SIZE || maxD2 <= 1e-12) {
    store<i32>(NODE_LEFT + <usize>(nodeId * 4), -1);
    store<i32>(NODE_RIGHT + <usize>(nodeId * 4), -1);
    return nodeId;
  }

  // Omohundro 2-pass farthest-pair heuristic for tight hypersphere split
  const p1Id = getPerm(farFromCentroid);
  const p1Ptr = ptPtr(p1Id);
  let bestD2: f32 = -1.0;
  let p2Idx = lo;
  for (let i = lo; i < hi; i++) {
    const d2 = distSqSIMD(p1Ptr, ptPtr(getPerm(i)));
    if (d2 > bestD2) {
      bestD2 = d2;
      p2Idx = i;
    }
  }
  const p2Id = getPerm(p2Idx);
  const p2Ptr = ptPtr(p2Id);

  // Partition [lo, hi) by closer pole (p1 vs p2)
  let i = lo;
  let j = hi - 1;
  while (i <= j) {
    const id = getPerm(i);
    const pp = ptPtr(id);
    if (distSqSIMD(pp, p1Ptr) <= distSqSIMD(pp, p2Ptr)) {
      i++;
    } else {
      const tmp = getPerm(j);
      setPerm(j, id);
      setPerm(i, tmp);
      j--;
    }
  }

  let mid = i;
  if (mid <= lo || mid >= hi) {
    mid = lo + (count >> 1);
  }

  const left = buildSubtree(lo, mid);
  const right = buildSubtree(mid, hi);
  store<i32>(NODE_LEFT + <usize>(nodeId * 4), left);
  store<i32>(NODE_RIGHT + <usize>(nodeId * 4), right);
  return nodeId;
}

export function buildBallTree(n: i32): i32 {
  numNodes = 0;
  for (let i = 0; i < n; i++) {
    setPerm(i, i);
  }
  return buildSubtree(0, n);
}

// Max-heap operations for top-K nearest neighbors
let heapSize: i32 = 0;
let heapCap: i32 = 8;

@inline
function heapPush(distSq: f32, id: i32): void {
  if (heapSize < heapCap) {
    let idx = heapSize++;
    while (idx > 0) {
      const parent = (idx - 1) >> 1;
      const pDist = load<f32>(HEAP_DIST + <usize>(parent * 4));
      if (pDist >= distSq) break;
      store<f32>(HEAP_DIST + <usize>(idx * 4), pDist);
      store<i32>(HEAP_ID + <usize>(idx * 4), load<i32>(HEAP_ID + <usize>(parent * 4)));
      idx = parent;
    }
    store<f32>(HEAP_DIST + <usize>(idx * 4), distSq);
    store<i32>(HEAP_ID + <usize>(idx * 4), id);
  } else if (distSq < load<f32>(HEAP_DIST)) {
    // Replace root and sift down
    let idx = 0;
    while (true) {
      const l = (idx << 1) + 1;
      const r = l + 1;
      let largest = idx;
      let largestDist = distSq;
      if (l < heapSize) {
        const ld = load<f32>(HEAP_DIST + <usize>(l * 4));
        if (ld > largestDist) {
          largest = l;
          largestDist = ld;
        }
      }
      if (r < heapSize) {
        const rd = load<f32>(HEAP_DIST + <usize>(r * 4));
        if (rd > largestDist) {
          largest = r;
          largestDist = rd;
        }
      }
      if (largest == idx) break;
      store<f32>(HEAP_DIST + <usize>(idx * 4), largestDist);
      store<i32>(HEAP_ID + <usize>(idx * 4), load<i32>(HEAP_ID + <usize>(largest * 4)));
      idx = largest;
    }
    store<f32>(HEAP_DIST + <usize>(idx * 4), distSq);
    store<i32>(HEAP_ID + <usize>(idx * 4), id);
  }
}

function searchNode(nodeId: i32, qPtr: usize, centerDist: f32): void {
  statNodesVisited++;
  const radius = load<f32>(NODE_RADIUS + <usize>(nodeId * 4));
  const minDist = centerDist - radius;
  if (heapSize == heapCap && minDist > 0.0 && minDist * minDist >= load<f32>(HEAP_DIST)) {
    statPruned++;
    return;
  }

  const left = load<i32>(NODE_LEFT + <usize>(nodeId * 4));
  if (left < 0) {
    statLeavesVisited++;
    const lo = load<i32>(NODE_LO + <usize>(nodeId * 4));
    const hi = load<i32>(NODE_HI + <usize>(nodeId * 4));
    for (let i = lo; i < hi; i++) {
      const id = getPerm(i);
      const d2 = distSqSIMD(qPtr, ptPtr(id));
      statDistEvals++;
      heapPush(d2, id);
    }
    return;
  }

  const right = load<i32>(NODE_RIGHT + <usize>(nodeId * 4));
  const dLeft = Mathf.sqrt(distSqSIMD(qPtr, centroidPtr(left)));
  const dRight = Mathf.sqrt(distSqSIMD(qPtr, centroidPtr(right)));
  statDistEvals += 2;

  if (dLeft <= dRight) {
    searchNode(left, qPtr, dLeft);
    searchNode(right, qPtr, dRight);
  } else {
    searchNode(right, qPtr, dRight);
    searchNode(left, qPtr, dLeft);
  }
}

export function queryBallTreeKNN(rootId: i32, qPtr: usize, k: i32): i32 {
  heapSize = 0;
  heapCap = k;
  const rootD = Mathf.sqrt(distSqSIMD(qPtr, centroidPtr(rootId)));
  statDistEvals++;
  searchNode(rootId, qPtr, rootD);

  // Sort heap ascending by distSq (insertion sort on K <= 16 elements)
  for (let i = 1; i < heapSize; i++) {
    const d = load<f32>(HEAP_DIST + <usize>(i * 4));
    const id = load<i32>(HEAP_ID + <usize>(i * 4));
    let j = i - 1;
    while (j >= 0) {
      const dj = load<f32>(HEAP_DIST + <usize>(j * 4));
      const idj = load<i32>(HEAP_ID + <usize>(j * 4));
      if (dj < d || (dj == d && idj < id)) break;
      store<f32>(HEAP_DIST + <usize>((j + 1) * 4), dj);
      store<i32>(HEAP_ID + <usize>((j + 1) * 4), idj);
      j--;
    }
    store<f32>(HEAP_DIST + <usize>((j + 1) * 4), d);
    store<i32>(HEAP_ID + <usize>((j + 1) * 4), id);
  }
  return heapSize;
}

export function getResultDistSq(rank: i32): f32 {
  return load<f32>(HEAP_DIST + <usize>(rank * 4));
}

export function getResultId(rank: i32): i32 {
  return load<i32>(HEAP_ID + <usize>(rank * 4));
}

export function getNodeRadius(nodeId: i32): f32 {
  return load<f32>(NODE_RADIUS + <usize>(nodeId * 4));
}

export function resetStats(): void {
  statNodesVisited = 0;
  statLeavesVisited = 0;
  statPruned = 0;
  statDistEvals = 0;
}
