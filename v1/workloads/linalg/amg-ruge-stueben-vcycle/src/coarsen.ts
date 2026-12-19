// Classical Ruge-Stueben Strength-of-Connection & Two-Pass C/F Coarsening (RS1 + RS2)
// Uses an O(N) doubly-linked bucket priority queue for RS1 lambda-measure selection.

import {
  arenaAllocI32,
  arenaAllocU8,
  arenaMark,
  arenaRewind,
  fillI32,
  zeroI32,
  zeroU8
} from "./arena";
import { csrColIdx, csrNnz, csrRowPtr, csrRows, csrVal } from "./csr";

export const CF_UNDECIDED: u8 = 0;
export const CF_COARSE: u8 = 1;
export const CF_FINE: u8 = 2;

// Output handles populated by rugeStuebenCoarsen()
export let lastSRp: usize = 0;
export let lastSCi: usize = 0;
export let lastCF: usize = 0;
export let lastCoarseMap: usize = 0;
export let lastNCoarse: i32 = 0;

// Bucket queue helper: insert node into bucket[lam]
@inline
function bucketInsert(node: i32, lam: i32, head: usize, prev: usize, next: usize): void {
  const hSlot = head + ((<usize>lam) << 2);
  const oldHead = load<i32>(hSlot);
  store<i32>(prev + ((<usize>node) << 2), -1);
  store<i32>(next + ((<usize>node) << 2), oldHead);
  if (oldHead != -1) {
    store<i32>(prev + ((<usize>oldHead) << 2), node);
  }
  store<i32>(hSlot, node);
}

// Bucket queue helper: remove node from bucket[lam]
@inline
function bucketRemove(node: i32, lam: i32, head: usize, prev: usize, next: usize): void {
  const p = load<i32>(prev + ((<usize>node) << 2));
  const nx = load<i32>(next + ((<usize>node) << 2));
  if (p != -1) {
    store<i32>(next + ((<usize>p) << 2), nx);
  } else {
    store<i32>(head + ((<usize>lam) << 2), nx);
  }
  if (nx != -1) {
    store<i32>(prev + ((<usize>nx) << 2), p);
  }
  store<i32>(prev + ((<usize>node) << 2), -1);
  store<i32>(next + ((<usize>node) << 2), -1);
}

// Compute Strength-of-Connection graph S, transpose S^T, and classical RS1 + RS2 C/F split.
// Leaves S (sRp, sCi), cf[0..n), and coarseMap[0..n) allocated on the arena for interpolation.
export function rugeStuebenCoarsen(aId: i32, theta: f64): i32 {
  const n = csrRows(aId);
  const nnz = csrNnz(aId);
  const aRp = csrRowPtr(aId);
  const aCi = csrColIdx(aId);
  const aVl = csrVal(aId);

  // Allocate persistent outputs needed by interpolation
  const sRp = arenaAllocI32(n + 1);
  const sCi = arenaAllocI32(nnz > 0 ? nnz : 1);
  const cf = arenaAllocU8(n);
  const coarseMap = arenaAllocI32(n);
  zeroU8(cf, n);

  // Step 1: Build Strength-of-Connection graph S
  // j in S_i iff j != i and -a_ij >= theta * max_{k != i} (-a_ik)
  let sPos: i32 = 0;
  store<i32>(sRp, 0);
  for (let i: i32 = 0; i < n; i++) {
    const start = load<i32>(aRp + ((<usize>i) << 2));
    const end = load<i32>(aRp + ((<usize>(i + 1)) << 2));
    let maxNeg: f64 = 0.0;
    for (let p: i32 = start; p < end; p++) {
      const j = load<i32>(aCi + ((<usize>p) << 2));
      if (j != i) {
        const neg = -load<f64>(aVl + ((<usize>p) << 3));
        if (neg > maxNeg) maxNeg = neg;
      }
    }
    if (maxNeg > 1.0e-15) {
      const thresh = theta * maxNeg;
      for (let p: i32 = start; p < end; p++) {
        const j = load<i32>(aCi + ((<usize>p) << 2));
        if (j != i && -load<f64>(aVl + ((<usize>p) << 3)) >= thresh) {
          store<i32>(sCi + ((<usize>sPos) << 2), j);
          sPos++;
        }
      }
    } else {
      // Isolated / diagonally decoupled point: mark directly as F-point
      store<u8>(cf + (<usize>i), CF_FINE);
    }
    store<i32>(sRp + ((<usize>(i + 1)) << 2), sPos);
  }

  // Scratch allocations for S^T, bucket queue, and RS2 markers (rewound after coarsening)
  const scratchMark = arenaMark();
  const stRp = arenaAllocI32(n + 1);
  const stCi = arenaAllocI32(sPos > 0 ? sPos : 1);
  const stWrite = arenaAllocI32(n);
  zeroI32(stRp, n + 1);

  for (let p: i32 = 0; p < sPos; p++) {
    const col = load<i32>(sCi + ((<usize>p) << 2));
    const slot = stRp + ((<usize>(col + 1)) << 2);
    store<i32>(slot, load<i32>(slot) + 1);
  }
  for (let i: i32 = 0; i < n; i++) {
    const cur = load<i32>(stRp + ((<usize>i) << 2));
    const nxt = load<i32>(stRp + ((<usize>(i + 1)) << 2));
    store<i32>(stRp + ((<usize>(i + 1)) << 2), cur + nxt);
    store<i32>(stWrite + ((<usize>i) << 2), cur);
  }
  for (let i: i32 = 0; i < n; i++) {
    const start = load<i32>(sRp + ((<usize>i) << 2));
    const end = load<i32>(sRp + ((<usize>(i + 1)) << 2));
    for (let p: i32 = start; p < end; p++) {
      const j = load<i32>(sCi + ((<usize>p) << 2));
      const wSlot = stWrite + ((<usize>j) << 2);
      const dst = load<i32>(wSlot);
      store<i32>(wSlot, dst + 1);
      store<i32>(stCi + ((<usize>dst) << 2), i);
    }
  }

  // Step 2: Ruge-Stueben First Pass (RS1) with O(N) bucket priority queue
  // Upper bound on lambda is bounded by 2 * max_deg + 1 <= n + 1
  const maxBuckets = n + 4;
  const lam = arenaAllocI32(n);
  const bHead = arenaAllocI32(maxBuckets);
  const bPrev = arenaAllocI32(n);
  const bNext = arenaAllocI32(n);
  fillI32(bHead, maxBuckets, -1);
  fillI32(bPrev, n, -1);
  fillI32(bNext, n, -1);

  let curMaxLam: i32 = -1;
  for (let i: i32 = 0; i < n; i++) {
    if (load<u8>(cf + (<usize>i)) != CF_UNDECIDED) {
      store<i32>(lam + ((<usize>i) << 2), 0);
      continue;
    }
    let l = load<i32>(stRp + ((<usize>(i + 1)) << 2)) - load<i32>(stRp + ((<usize>i) << 2));
    if (l >= maxBuckets) l = maxBuckets - 1;
    store<i32>(lam + ((<usize>i) << 2), l);
    if (l == 0) {
      // Influences nothing strongly -> safe F-point
      store<u8>(cf + (<usize>i), CF_FINE);
    } else {
      bucketInsert(i, l, bHead, bPrev, bNext);
      if (l > curMaxLam) curMaxLam = l;
    }
  }

  while (curMaxLam >= 0) {
    const i = load<i32>(bHead + ((<usize>curMaxLam) << 2));
    if (i == -1) {
      curMaxLam--;
      continue;
    }

    // Pop max-measure point i and promote to C-point
    bucketRemove(i, curMaxLam, bHead, bPrev, bNext);
    store<u8>(cf + (<usize>i), CF_COARSE);

    // Every undecided point j strongly influenced by i becomes an F-point
    const stStart = load<i32>(stRp + ((<usize>i) << 2));
    const stEnd = load<i32>(stRp + ((<usize>(i + 1)) << 2));
    for (let p: i32 = stStart; p < stEnd; p++) {
      const j = load<i32>(stCi + ((<usize>p) << 2));
      if (load<u8>(cf + (<usize>j)) != CF_UNDECIDED) continue;

      const jLam = load<i32>(lam + ((<usize>j) << 2));
      bucketRemove(j, jLam, bHead, bPrev, bNext);
      store<u8>(cf + (<usize>j), CF_FINE);

      // Increment lambda for every undecided k that newly-fine j strongly depends on
      const sjStart = load<i32>(sRp + ((<usize>j) << 2));
      const sjEnd = load<i32>(sRp + ((<usize>(j + 1)) << 2));
      for (let q: i32 = sjStart; q < sjEnd; q++) {
        const k = load<i32>(sCi + ((<usize>q) << 2));
        if (load<u8>(cf + (<usize>k)) != CF_UNDECIDED) continue;
        const kLam = load<i32>(lam + ((<usize>k) << 2));
        if (kLam + 1 < maxBuckets) {
          bucketRemove(k, kLam, bHead, bPrev, bNext);
          const newLam = kLam + 1;
          store<i32>(lam + ((<usize>k) << 2), newLam);
          bucketInsert(k, newLam, bHead, bPrev, bNext);
          if (newLam > curMaxLam) curMaxLam = newLam;
        }
      }
    }

    // Standard RS1 refinement: decrement lambda for undecided k that newly-coarse i strongly depends on
    const siStart = load<i32>(sRp + ((<usize>i) << 2));
    const siEnd = load<i32>(sRp + ((<usize>(i + 1)) << 2));
    for (let p: i32 = siStart; p < siEnd; p++) {
      const k = load<i32>(sCi + ((<usize>p) << 2));
      if (load<u8>(cf + (<usize>k)) != CF_UNDECIDED) continue;
      const kLam = load<i32>(lam + ((<usize>k) << 2));
      if (kLam > 0) {
        bucketRemove(k, kLam, bHead, bPrev, bNext);
        const newLam = kLam - 1;
        store<i32>(lam + ((<usize>k) << 2), newLam);
        bucketInsert(k, newLam, bHead, bPrev, bNext);
      }
    }
  }

  // Step 3: Ruge-Stueben Second Pass (RS2)
  // Ensure every strong F-F connection (i, j) shares a common strong C-point
  const cMark = arenaAllocI32(n);
  zeroI32(cMark, n);

  for (let i: i32 = 0; i < n; i++) {
    if (load<u8>(cf + (<usize>i)) != CF_FINE) continue;
    const stamp = i + 1;
    const siStart = load<i32>(sRp + ((<usize>i) << 2));
    const siEnd = load<i32>(sRp + ((<usize>(i + 1)) << 2));

    // Mark all strong C-neighbors of i
    for (let p: i32 = siStart; p < siEnd; p++) {
      const k = load<i32>(sCi + ((<usize>p) << 2));
      if (load<u8>(cf + (<usize>k)) == CF_COARSE) {
        store<i32>(cMark + ((<usize>k) << 2), stamp);
      }
    }

    let tentativeC: i32 = -1;
    for (let p: i32 = siStart; p < siEnd; p++) {
      const j = load<i32>(sCi + ((<usize>p) << 2));
      if (load<u8>(cf + (<usize>j)) != CF_FINE) continue;

      // Search for common strong C-neighbor between i and j
      const sjStart = load<i32>(sRp + ((<usize>j) << 2));
      const sjEnd = load<i32>(sRp + ((<usize>(j + 1)) << 2));
      let hasCommon: bool = false;
      for (let q: i32 = sjStart; q < sjEnd; q++) {
        const m = load<i32>(sCi + ((<usize>q) << 2));
        if (load<i32>(cMark + ((<usize>m) << 2)) == stamp) {
          hasCommon = true;
          break;
        }
      }

      if (!hasCommon) {
        if (tentativeC == -1) {
          tentativeC = j;
          store<i32>(cMark + ((<usize>j) << 2), stamp);
        } else {
          // Two unmediated strong F-neighbors: promote i itself to C-point
          store<u8>(cf + (<usize>i), CF_COARSE);
          tentativeC = -1;
          break;
        }
      }
    }

    if (tentativeC != -1) {
      store<u8>(cf + (<usize>tentativeC), CF_COARSE);
    }
  }

  arenaRewind(scratchMark);

  // Step 4: Number C-points densely in [0 .. nCoarse)
  let nCoarse: i32 = 0;
  for (let i: i32 = 0; i < n; i++) {
    if (load<u8>(cf + (<usize>i)) == CF_COARSE) {
      store<i32>(coarseMap + ((<usize>i) << 2), nCoarse);
      nCoarse++;
    } else {
      store<i32>(coarseMap + ((<usize>i) << 2), -1);
    }
  }

  lastSRp = sRp;
  lastSCi = sCi;
  lastCF = cf;
  lastCoarseMap = coarseMap;
  lastNCoarse = nCoarse;
  return nCoarse;
}
