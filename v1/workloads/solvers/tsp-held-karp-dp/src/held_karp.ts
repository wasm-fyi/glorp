import { getDist, MAX_CITIES } from "./instances";

const MAX_M: i32 = MAX_CITIES - 1; // 17 non-zero cities
const MAX_MASKS: i32 = 1 << MAX_M; // 131072
const INF_PACKED: u32 = 0xFFFFFFFF;
const INF_COST: u32 = 0x07FFFFFF; // 27-bit cost cap
const START_PARENT: u32 = 17;

// Packed entry: (cost << 5) | parent_idx (parent_idx in 0..16, or 17 for city 0)
const DP_PTR: usize = memory.data(MAX_MASKS * MAX_M * 4);
const MASK_ORDER_PTR: usize = memory.data(MAX_MASKS * 4);
const BUCKET_CNT_PTR: usize = memory.data((MAX_M + 1) * 4);
const BUCKET_OFF_PTR: usize = memory.data((MAX_M + 2) * 4);
export const TOUR_PTR: usize = memory.data(MAX_CITIES * 4);

export let lastTransitions: u64 = 0;

@inline
function packEntry(cost: u32, parent: u32): u32 {
  return (cost << 5) | (parent & 31);
}

@inline
function entryCost(packed: u32): u32 {
  return packed >> 5;
}

@inline
function entryParent(packed: u32): u32 {
  return packed & 31;
}

function buildPopcountBuckets(m: i32): void {
  const numMasks: i32 = 1 << m;
  for (let k: i32 = 0; k <= m; k++) {
    store<i32>(BUCKET_CNT_PTR + (<usize>k << 2), 0);
  }
  for (let mask: i32 = 1; mask < numMasks; mask++) {
    const pc = popcnt<i32>(mask);
    const off = <usize>pc << 2;
    store<i32>(BUCKET_CNT_PTR + off, load<i32>(BUCKET_CNT_PTR + off) + 1);
  }
  let acc: i32 = 0;
  for (let k: i32 = 0; k <= m; k++) {
    store<i32>(BUCKET_OFF_PTR + (<usize>k << 2), acc);
    acc += load<i32>(BUCKET_CNT_PTR + (<usize>k << 2));
    store<i32>(BUCKET_CNT_PTR + (<usize>k << 2), 0);
  }
  store<i32>(BUCKET_OFF_PTR + (<usize>(m + 1) << 2), acc);

  for (let mask: i32 = 1; mask < numMasks; mask++) {
    const pc = popcnt<i32>(mask);
    const idx = load<i32>(BUCKET_OFF_PTR + (<usize>pc << 2)) + load<i32>(BUCKET_CNT_PTR + (<usize>pc << 2));
    store<i32>(BUCKET_CNT_PTR + (<usize>pc << 2), load<i32>(BUCKET_CNT_PTR + (<usize>pc << 2)) + 1);
    store<i32>(MASK_ORDER_PTR + (<usize>idx << 2), mask);
  }
}

export function solveHeldKarp(n: i32): u32 {
  const m = n - 1;
  const numMasks: i32 = 1 << m;
  const fullMask: i32 = numMasks - 1;
  lastTransitions = 0;

  buildPopcountBuckets(m);

  // Initialize DP table for active states
  const totalStates = numMasks * m;
  for (let idx: i32 = 0; idx < totalStates; idx++) {
    store<u32>(DP_PTR + (<usize>idx << 2), INF_PACKED);
  }

  // Base cases: 0 -> (u + 1)
  for (let u: i32 = 0; u < m; u++) {
    const mask = 1 << u;
    const d = getDist(n, 0, u + 1);
    store<u32>(DP_PTR + (<usize>(mask * m + u) << 2), packEntry(d, START_PARENT));
  }

  // Forward DP in ascending popcount order (push transitions to unset bits)
  for (let sz: i32 = 1; sz < m; sz++) {
    const startIdx = load<i32>(BUCKET_OFF_PTR + (<usize>sz << 2));
    const endIdx = load<i32>(BUCKET_OFF_PTR + (<usize>(sz + 1) << 2));

    for (let bi: i32 = startIdx; bi < endIdx; bi++) {
      const mask = load<i32>(MASK_ORDER_PTR + (<usize>bi << 2));
      const baseOff = mask * m;
      const availBase = fullMask ^ mask;

      let rem = mask;
      while (rem != 0) {
        const u = ctz<i32>(rem);
        rem &= rem - 1;

        const packed = load<u32>(DP_PTR + (<usize>(baseOff + u) << 2));
        if (packed == INF_PACKED) continue;
        const curCost = entryCost(packed);
        const uCity = u + 1;

        let avail = availBase;
        while (avail != 0) {
          const v = ctz<i32>(avail);
          avail &= avail - 1;

          const nextMask = mask | (1 << v);
          const candCost = curCost + getDist(n, uCity, v + 1);
          const dstPtr = DP_PTR + (<usize>(nextMask * m + v) << 2);
          const existing = load<u32>(dstPtr);
          if (candCost < entryCost(existing)) {
            store<u32>(dstPtr, packEntry(candCost, <u32>u));
          }
          lastTransitions++;
        }
      }
    }
  }

  // Close tour back to city 0
  let bestCost: u32 = INF_COST;
  let bestLast: i32 = -1;
  const fullOff = fullMask * m;
  for (let u: i32 = 0; u < m; u++) {
    const packed = load<u32>(DP_PTR + (<usize>(fullOff + u) << 2));
    if (packed == INF_PACKED) continue;
    const total = entryCost(packed) + getDist(n, u + 1, 0);
    if (total < bestCost) {
      bestCost = total;
      bestLast = u;
    }
  }

  // Reconstruct tour backward using parent backpointers
  store<i32>(TOUR_PTR, 0);
  let curMask = fullMask;
  let curNode = bestLast;
  for (let pos: i32 = n - 1; pos >= 1; pos--) {
    store<i32>(TOUR_PTR + (<usize>pos << 2), curNode + 1);
    const packed = load<u32>(DP_PTR + (<usize>(curMask * m + curNode) << 2));
    const prev = <i32>entryParent(packed);
    curMask ^= (1 << curNode);
    curNode = prev;
  }

  return bestCost;
}

export function verifyTour(n: i32, expectedCost: u32): bool {
  if (load<i32>(TOUR_PTR) != 0) return false;
  let seenMask: u32 = 0;
  let totalCost: u32 = 0;
  for (let i: i32 = 0; i < n; i++) {
    const u = load<i32>(TOUR_PTR + (<usize>i << 2));
    const v = load<i32>(TOUR_PTR + (<usize>((i + 1) % n) << 2));
    if (u < 0 || u >= n) return false;
    const bit = <u32>1 << u;
    if ((seenMask & bit) != 0) return false;
    seenMask |= bit;
    totalCost += getDist(n, u, v);
  }
  const allMask: u32 = (<u32>1 << n) - 1;
  return seenMask == allMask && totalCost == expectedCost;
}

// Brute-force DFS exact TSP oracle for small n <= 10 verification
let bfBest: u32 = INF_COST;

function bfDfs(n: i32, last: i32, visitedMask: u32, cost: u32): void {
  if (cost >= bfBest) return;
  const allMask: u32 = (<u32>1 << n) - 1;
  if (visitedMask == allMask) {
    const total = cost + getDist(n, last, 0);
    if (total < bfBest) bfBest = total;
    return;
  }
  for (let nxt: i32 = 1; nxt < n; nxt++) {
    const bit = <u32>1 << nxt;
    if ((visitedMask & bit) == 0) {
      bfDfs(n, nxt, visitedMask | bit, cost + getDist(n, last, nxt));
    }
  }
}

export function bruteForceExactTsp(n: i32): u32 {
  bfBest = INF_COST;
  bfDfs(n, 0, 1, 0);
  return bfBest;
}
