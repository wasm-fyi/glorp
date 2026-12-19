import {
  relL0Len,
  getLevelKey,
  getChildStart,
  getChildEnd,
  gallopSeek
} from "./trie";

// Leapfrog Triejoin Engine (Veldhuizen WCOJ)
// Static iterator pool and backtracking evaluation stack (zero heap allocations)

export const MAX_ITERS: i32 = 8;
export const MAX_VARS: i32 = 6;
export const MAX_DEPTH: i32 = 3;

// Per-iterator state: relId, depth (-1 = unpositioned root), curPos[3], endPos[3]
const ITER_REL_PTR: usize = memory.data(8 * 4);
const ITER_DEPTH_PTR: usize = memory.data(8 * 4);
const ITER_POS_PTR: usize = memory.data(8 * 3 * 4);
const ITER_END_PTR: usize = memory.data(8 * 3 * 4);

// Query binding plan per variable depth v in [0, numVars):
// varIterCount[v], varIters[v * MAX_ITERS + j]
const VAR_ITER_CNT_PTR: usize = memory.data(6 * 4);
const VAR_ITERS_PTR: usize = memory.data(6 * 8 * 4);

// Active Leapfrog state per variable depth v:
const LF_AT_END_PTR: usize = memory.data(6 * 4);
const LF_P_PTR: usize = memory.data(6 * 4);
const LF_KEY_PTR: usize = memory.data(6 * 4);
const LF_ORDER_PTR: usize = memory.data(6 * 8 * 4);

let gIterCount: i32 = 0;
let gNumVars: i32 = 0;
let gMatchCount: u64 = 0;
let gMatchChecksum: u64 = 0;
const BOUND_KEYS_PTR: usize = memory.data(6 * 4);

export function resetJoinPlan(numVars: i32): void {
  gIterCount = 0;
  gNumVars = numVars;
  memory.fill(VAR_ITER_CNT_PTR, 0, (<usize>MAX_VARS) << 2);
}

export function addRelationAtom(relId: i32, var0: i32, var1: i32, var2: i32): i32 {
  const iterId = gIterCount++;
  store<i32>(ITER_REL_PTR + ((<usize>iterId) << 2), relId);
  store<i32>(ITER_DEPTH_PTR + ((<usize>iterId) << 2), -1);

  if (var0 >= 0) {
    const cnt = load<i32>(VAR_ITER_CNT_PTR + ((<usize>var0) << 2));
    store<i32>(VAR_ITERS_PTR + ((<usize>(var0 * MAX_ITERS + cnt)) << 2), iterId);
    store<i32>(VAR_ITER_CNT_PTR + ((<usize>var0) << 2), cnt + 1);
  }
  if (var1 >= 0) {
    const cnt = load<i32>(VAR_ITER_CNT_PTR + ((<usize>var1) << 2));
    store<i32>(VAR_ITERS_PTR + ((<usize>(var1 * MAX_ITERS + cnt)) << 2), iterId);
    store<i32>(VAR_ITER_CNT_PTR + ((<usize>var1) << 2), cnt + 1);
  }
  if (var2 >= 0) {
    const cnt = load<i32>(VAR_ITER_CNT_PTR + ((<usize>var2) << 2));
    store<i32>(VAR_ITERS_PTR + ((<usize>(var2 * MAX_ITERS + cnt)) << 2), iterId);
    store<i32>(VAR_ITER_CNT_PTR + ((<usize>var2) << 2), cnt + 1);
  }
  return iterId;
}

@inline
function iterOpen(iterId: i32): bool {
  const prevDepth = load<i32>(ITER_DEPTH_PTR + ((<usize>iterId) << 2));
  const newDepth = prevDepth + 1;
  const relId = load<i32>(ITER_REL_PTR + ((<usize>iterId) << 2));

  let start: i32 = 0;
  let end: i32 = 0;
  if (newDepth == 0) {
    start = 0;
    end = relL0Len(relId);
  } else {
    const parentPos = load<i32>(ITER_POS_PTR + ((<usize>(iterId * MAX_DEPTH + prevDepth)) << 2));
    start = getChildStart(relId, prevDepth, parentPos);
    end = getChildEnd(relId, prevDepth, parentPos);
  }

  store<i32>(ITER_DEPTH_PTR + ((<usize>iterId) << 2), newDepth);
  store<i32>(ITER_POS_PTR + ((<usize>(iterId * MAX_DEPTH + newDepth)) << 2), start);
  store<i32>(ITER_END_PTR + ((<usize>(iterId * MAX_DEPTH + newDepth)) << 2), end);
  return start < end;
}

@inline
function iterUp(iterId: i32): void {
  const d = load<i32>(ITER_DEPTH_PTR + ((<usize>iterId) << 2));
  store<i32>(ITER_DEPTH_PTR + ((<usize>iterId) << 2), d - 1);
}

@inline
function iterKey(iterId: i32): u32 {
  const d = load<i32>(ITER_DEPTH_PTR + ((<usize>iterId) << 2));
  const relId = load<i32>(ITER_REL_PTR + ((<usize>iterId) << 2));
  const pos = load<i32>(ITER_POS_PTR + ((<usize>(iterId * MAX_DEPTH + d)) << 2));
  return getLevelKey(relId, d, pos);
}

@inline
function iterNext(iterId: i32): bool {
  const d = load<i32>(ITER_DEPTH_PTR + ((<usize>iterId) << 2));
  const slot = (<usize>(iterId * MAX_DEPTH + d)) << 2;
  const nextPos = load<i32>(ITER_POS_PTR + slot) + 1;
  const endPos = load<i32>(ITER_END_PTR + slot);
  store<i32>(ITER_POS_PTR + slot, nextPos);
  return nextPos < endPos;
}

@inline
function iterSeek(iterId: i32, target: u32): bool {
  const d = load<i32>(ITER_DEPTH_PTR + ((<usize>iterId) << 2));
  const relId = load<i32>(ITER_REL_PTR + ((<usize>iterId) << 2));
  const slot = (<usize>(iterId * MAX_DEPTH + d)) << 2;
  const curPos = load<i32>(ITER_POS_PTR + slot);
  const endPos = load<i32>(ITER_END_PTR + slot);
  const foundPos = gallopSeek(relId, d, curPos, endPos, target);
  store<i32>(ITER_POS_PTR + slot, foundPos);
  return foundPos < endPos;
}

function leapfrogSearch(v: i32): bool {
  const k = load<i32>(VAR_ITER_CNT_PTR + ((<usize>v) << 2));
  const orderBase = v * MAX_ITERS;
  let p = load<i32>(LF_P_PTR + ((<usize>v) << 2));
  const prevP = (p + k - 1) % k;
  let maxKey = iterKey(load<i32>(LF_ORDER_PTR + ((<usize>(orderBase + prevP)) << 2)));

  while (true) {
    const iterId = load<i32>(LF_ORDER_PTR + ((<usize>(orderBase + p)) << 2));
    const x = iterKey(iterId);
    if (x == maxKey) {
      store<i32>(LF_P_PTR + ((<usize>v) << 2), p);
      store<u32>(LF_KEY_PTR + ((<usize>v) << 2), x);
      return true;
    }
    if (!iterSeek(iterId, maxKey)) {
      store<i32>(LF_AT_END_PTR + ((<usize>v) << 2), 1);
      return false;
    }
    maxKey = iterKey(iterId);
    p = (p + 1) % k;
  }
}

function leapfrogInit(v: i32): bool {
  const k = load<i32>(VAR_ITER_CNT_PTR + ((<usize>v) << 2));
  const atomBase = v * MAX_ITERS;
  const orderBase = v * MAX_ITERS;

  for (let i: i32 = 0; i < k; i++) {
    const iterId = load<i32>(VAR_ITERS_PTR + ((<usize>(atomBase + i)) << 2));
    if (!iterOpen(iterId)) {
      // Must undo already-opened iterators at this level
      for (let u: i32 = 0; u <= i; u++) {
        iterUp(load<i32>(VAR_ITERS_PTR + ((<usize>(atomBase + u)) << 2)));
      }
      store<i32>(LF_AT_END_PTR + ((<usize>v) << 2), 1);
      return false;
    }
    store<i32>(LF_ORDER_PTR + ((<usize>(orderBase + i)) << 2), iterId);
  }

  // Insertion sort k <= 8 iterators by their initial key()
  for (let i: i32 = 1; i < k; i++) {
    const id = load<i32>(LF_ORDER_PTR + ((<usize>(orderBase + i)) << 2));
    const keyI = iterKey(id);
    let j = i - 1;
    while (j >= 0 && iterKey(load<i32>(LF_ORDER_PTR + ((<usize>(orderBase + j)) << 2))) > keyI) {
      store<i32>(
        LF_ORDER_PTR + ((<usize>(orderBase + j + 1)) << 2),
        load<i32>(LF_ORDER_PTR + ((<usize>(orderBase + j)) << 2))
      );
      j--;
    }
    store<i32>(LF_ORDER_PTR + ((<usize>(orderBase + j + 1)) << 2), id);
  }

  store<i32>(LF_AT_END_PTR + ((<usize>v) << 2), 0);
  store<i32>(LF_P_PTR + ((<usize>v) << 2), 0);
  return leapfrogSearch(v);
}

function leapfrogNext(v: i32): bool {
  const k = load<i32>(VAR_ITER_CNT_PTR + ((<usize>v) << 2));
  const orderBase = v * MAX_ITERS;
  let p = load<i32>(LF_P_PTR + ((<usize>v) << 2));
  const iterId = load<i32>(LF_ORDER_PTR + ((<usize>(orderBase + p)) << 2));
  if (!iterNext(iterId)) {
    store<i32>(LF_AT_END_PTR + ((<usize>v) << 2), 1);
    return false;
  }
  p = (p + 1) % k;
  store<i32>(LF_P_PTR + ((<usize>v) << 2), p);
  return leapfrogSearch(v);
}

function leapfrogClose(v: i32): void {
  const k = load<i32>(VAR_ITER_CNT_PTR + ((<usize>v) << 2));
  const atomBase = v * MAX_ITERS;
  for (let i: i32 = 0; i < k; i++) {
    iterUp(load<i32>(VAR_ITERS_PTR + ((<usize>(atomBase + i)) << 2)));
  }
}

function evalDepth(v: i32): void {
  if (!leapfrogInit(v)) return;

  const isLeaf = (v + 1 == gNumVars);
  while (true) {
    const key = load<u32>(LF_KEY_PTR + ((<usize>v) << 2));
    store<u32>(BOUND_KEYS_PTR + ((<usize>v) << 2), key);

    if (isLeaf) {
      gMatchCount++;
      let tupleHash: u64 = 0x9E3779B97F4A7C15;
      for (let d: i32 = 0; d < gNumVars; d++) {
        const kv = <u64>load<u32>(BOUND_KEYS_PTR + ((<usize>d) << 2));
        tupleHash ^= kv + 0x517cc1b727220a95 + (tupleHash << 6) + (tupleHash >> 2);
      }
      gMatchChecksum += tupleHash;
    } else {
      evalDepth(v + 1);
    }

    if (!leapfrogNext(v)) break;
  }

  leapfrogClose(v);
}

export function runTriejoin(): void {
  gMatchCount = 0;
  gMatchChecksum = 0;
  evalDepth(0);
}

export function getMatchCount(): u64 {
  return gMatchCount;
}

export function getMatchChecksum(): u64 {
  return gMatchChecksum;
}
