// Compressed Sorted CSR Trie for 1-, 2-, and 3-ary relations + Galloping SIMD128 Seek

export const MAX_TUPLES: i32 = 8192;
export const MAX_RELS: i32 = 6;
export const MAX_ARENA_L0: i32 = 8192;
export const MAX_ARENA_L1: i32 = 32768;
export const MAX_ARENA_L2: i32 = 32768;

// Relation descriptor fields (8 * i32 = 32 bytes per relation)
const REL_DESC_PTR: usize = memory.data(6 * 32);

// Arena for trie levels
const L0_KEYS_PTR: usize = memory.data(8192 * 4);
const L0_PTRS_PTR: usize = memory.data(8192 * 4);
const L1_KEYS_PTR: usize = memory.data(32768 * 4);
const L1_PTRS_PTR: usize = memory.data(32768 * 4);
const L2_KEYS_PTR: usize = memory.data(32768 * 4);

// Staging buffer for sorting/deduping tuples before compiling into a Trie
const STAGE_A_PTR: usize = memory.data(8192 * 4);
const STAGE_B_PTR: usize = memory.data(8192 * 4);
const STAGE_C_PTR: usize = memory.data(8192 * 4);
const STAGE_IDX_PTR: usize = memory.data(8192 * 4);
const QS_LO_PTR: usize = memory.data(64 * 4);
const QS_HI_PTR: usize = memory.data(64 * 4);

let gRelCount: i32 = 0;
let gUsedL0: i32 = 0;
let gUsedL1: i32 = 0;
let gUsedL2: i32 = 0;
let gStageCount: i32 = 0;
let gStageArity: i32 = 2;

export function resetTrieArena(): void {
  gRelCount = 0;
  gUsedL0 = 0;
  gUsedL1 = 0;
  gUsedL2 = 0;
  gStageCount = 0;
}

export function beginStaging(arity: i32): void {
  gStageArity = arity;
  gStageCount = 0;
}

@inline
export function pushStage1(a: u32): void {
  const i = gStageCount;
  if (i >= MAX_TUPLES) return;
  store<u32>(STAGE_A_PTR + ((<usize>i) << 2), a);
  store<i32>(STAGE_IDX_PTR + ((<usize>i) << 2), i);
  gStageCount = i + 1;
}

@inline
export function pushStage2(a: u32, b: u32): void {
  const i = gStageCount;
  if (i >= MAX_TUPLES) return;
  const off = (<usize>i) << 2;
  store<u32>(STAGE_A_PTR + off, a);
  store<u32>(STAGE_B_PTR + off, b);
  store<i32>(STAGE_IDX_PTR + off, i);
  gStageCount = i + 1;
}

@inline
export function pushStage3(a: u32, b: u32, c: u32): void {
  const i = gStageCount;
  if (i >= MAX_TUPLES) return;
  const off = (<usize>i) << 2;
  store<u32>(STAGE_A_PTR + off, a);
  store<u32>(STAGE_B_PTR + off, b);
  store<u32>(STAGE_C_PTR + off, c);
  store<i32>(STAGE_IDX_PTR + off, i);
  gStageCount = i + 1;
}

@inline
function cmpStage(idxA: i32, idxB: i32, arity: i32): i32 {
  const offA = (<usize>idxA) << 2;
  const offB = (<usize>idxB) << 2;
  const a0 = load<u32>(STAGE_A_PTR + offA);
  const b0 = load<u32>(STAGE_A_PTR + offB);
  if (a0 != b0) return a0 < b0 ? -1 : 1;
  if (arity >= 2) {
    const a1 = load<u32>(STAGE_B_PTR + offA);
    const b1 = load<u32>(STAGE_B_PTR + offB);
    if (a1 != b1) return a1 < b1 ? -1 : 1;
    if (arity >= 3) {
      const a2 = load<u32>(STAGE_C_PTR + offA);
      const b2 = load<u32>(STAGE_C_PTR + offB);
      if (a2 != b2) return a2 < b2 ? -1 : 1;
    }
  }
  return 0;
}

function sortStaging(): void {
  const n = gStageCount;
  if (n <= 1) return;
  const arity = gStageArity;

  let top: i32 = 0;
  store<i32>(QS_LO_PTR, 0);
  store<i32>(QS_HI_PTR, n - 1);

  while (top >= 0) {
    const lo = load<i32>(QS_LO_PTR + ((<usize>top) << 2));
    const hi = load<i32>(QS_HI_PTR + ((<usize>top) << 2));
    top--;

    if (hi - lo <= 16) {
      for (let i = lo + 1; i <= hi; i++) {
        const keyIdx = load<i32>(STAGE_IDX_PTR + ((<usize>i) << 2));
        let j = i - 1;
        while (j >= lo && cmpStage(load<i32>(STAGE_IDX_PTR + ((<usize>j) << 2)), keyIdx, arity) > 0) {
          store<i32>(STAGE_IDX_PTR + ((<usize>(j + 1)) << 2), load<i32>(STAGE_IDX_PTR + ((<usize>j) << 2)));
          j--;
        }
        store<i32>(STAGE_IDX_PTR + ((<usize>(j + 1)) << 2), keyIdx);
      }
      continue;
    }

    const mid = lo + ((hi - lo) >> 1);
    const loIdx = load<i32>(STAGE_IDX_PTR + ((<usize>lo) << 2));
    const midIdx = load<i32>(STAGE_IDX_PTR + ((<usize>mid) << 2));
    const hiIdx = load<i32>(STAGE_IDX_PTR + ((<usize>hi) << 2));
    if (cmpStage(midIdx, loIdx, arity) < 0) {
      store<i32>(STAGE_IDX_PTR + ((<usize>lo) << 2), midIdx);
      store<i32>(STAGE_IDX_PTR + ((<usize>mid) << 2), loIdx);
    }
    if (cmpStage(load<i32>(STAGE_IDX_PTR + ((<usize>hi) << 2)), load<i32>(STAGE_IDX_PTR + ((<usize>lo) << 2)), arity) < 0) {
      const a = load<i32>(STAGE_IDX_PTR + ((<usize>lo) << 2));
      store<i32>(STAGE_IDX_PTR + ((<usize>lo) << 2), load<i32>(STAGE_IDX_PTR + ((<usize>hi) << 2)));
      store<i32>(STAGE_IDX_PTR + ((<usize>hi) << 2), a);
    }
    if (cmpStage(load<i32>(STAGE_IDX_PTR + ((<usize>mid) << 2)), load<i32>(STAGE_IDX_PTR + ((<usize>hi) << 2)), arity) < 0) {
      const a = load<i32>(STAGE_IDX_PTR + ((<usize>mid) << 2));
      store<i32>(STAGE_IDX_PTR + ((<usize>mid) << 2), load<i32>(STAGE_IDX_PTR + ((<usize>hi) << 2)));
      store<i32>(STAGE_IDX_PTR + ((<usize>hi) << 2), a);
    }

    const pivotIdx = load<i32>(STAGE_IDX_PTR + ((<usize>hi) << 2));
    let i = lo;
    for (let j = lo; j < hi; j++) {
      const jIdx = load<i32>(STAGE_IDX_PTR + ((<usize>j) << 2));
      if (cmpStage(jIdx, pivotIdx, arity) <= 0) {
        const iIdx = load<i32>(STAGE_IDX_PTR + ((<usize>i) << 2));
        store<i32>(STAGE_IDX_PTR + ((<usize>i) << 2), jIdx);
        store<i32>(STAGE_IDX_PTR + ((<usize>j) << 2), iIdx);
        i++;
      }
    }
    const iIdx = load<i32>(STAGE_IDX_PTR + ((<usize>i) << 2));
    store<i32>(STAGE_IDX_PTR + ((<usize>i) << 2), pivotIdx);
    store<i32>(STAGE_IDX_PTR + ((<usize>hi) << 2), iIdx);

    if (i - 1 > lo) {
      top++;
      store<i32>(QS_LO_PTR + ((<usize>top) << 2), lo);
      store<i32>(QS_HI_PTR + ((<usize>top) << 2), i - 1);
    }
    if (i + 1 < hi) {
      top++;
      store<i32>(QS_LO_PTR + ((<usize>top) << 2), i + 1);
      store<i32>(QS_HI_PTR + ((<usize>top) << 2), hi);
    }
  }
}

export function commitStagedTrie(): i32 {
  const relId = gRelCount++;
  const arity = gStageArity;
  sortStaging();

  const l0Base = gUsedL0;
  const l1Base = gUsedL1;
  const l2Base = gUsedL2;

  let l0Len: i32 = 0;
  let l1Len: i32 = 0;
  let l2Len: i32 = 0;

  let prevA: u32 = 0xFFFFFFFF;
  let prevB: u32 = 0xFFFFFFFF;
  let prevC: u32 = 0xFFFFFFFF;
  let hasPrev: bool = false;

  for (let s: i32 = 0; s < gStageCount; s++) {
    const idx = load<i32>(STAGE_IDX_PTR + ((<usize>s) << 2));
    const off = (<usize>idx) << 2;
    const a = load<u32>(STAGE_A_PTR + off);
    const b = arity >= 2 ? load<u32>(STAGE_B_PTR + off) : 0;
    const c = arity >= 3 ? load<u32>(STAGE_C_PTR + off) : 0;

    if (hasPrev && a == prevA && (arity < 2 || b == prevB) && (arity < 3 || c == prevC)) {
      continue; // Deduplicate identical tuple
    }

    if (!hasPrev || a != prevA) {
      store<u32>(L0_KEYS_PTR + ((<usize>(l0Base + l0Len)) << 2), a);
      store<i32>(L0_PTRS_PTR + ((<usize>(l0Base + l0Len)) << 2), l1Len);
      l0Len++;
      prevA = a;
      prevB = 0xFFFFFFFF;
      prevC = 0xFFFFFFFF;
    }

    if (arity >= 2 && (!hasPrev || b != prevB)) {
      store<u32>(L1_KEYS_PTR + ((<usize>(l1Base + l1Len)) << 2), b);
      store<i32>(L1_PTRS_PTR + ((<usize>(l1Base + l1Len)) << 2), l2Len);
      l1Len++;
      prevB = b;
      prevC = 0xFFFFFFFF;
    }

    if (arity >= 3) {
      store<u32>(L2_KEYS_PTR + ((<usize>(l2Base + l2Len)) << 2), c);
      l2Len++;
      prevC = c;
    }

    hasPrev = true;
  }

  // Sentinel end pointers for CSR child ranges
  store<i32>(L0_PTRS_PTR + ((<usize>(l0Base + l0Len)) << 2), l1Len);
  if (arity >= 2) {
    store<i32>(L1_PTRS_PTR + ((<usize>(l1Base + l1Len)) << 2), l2Len);
  }

  gUsedL0 = l0Base + l0Len + 1;
  gUsedL1 = l1Base + l1Len + 1;
  gUsedL2 = l2Base + l2Len;

  const desc = REL_DESC_PTR + (<usize>relId) * 32;
  store<i32>(desc, arity);
  store<i32>(desc + 4, l0Base);
  store<i32>(desc + 8, l0Len);
  store<i32>(desc + 12, l1Base);
  store<i32>(desc + 16, l1Len);
  store<i32>(desc + 20, l2Base);
  store<i32>(desc + 24, l2Len);

  return relId;
}

@inline
export function relArity(relId: i32): i32 {
  return load<i32>(REL_DESC_PTR + (<usize>relId) * 32);
}

@inline
export function relL0Base(relId: i32): i32 {
  return load<i32>(REL_DESC_PTR + (<usize>relId) * 32 + 4);
}

@inline
export function relL0Len(relId: i32): i32 {
  return load<i32>(REL_DESC_PTR + (<usize>relId) * 32 + 8);
}

@inline
export function relL1Base(relId: i32): i32 {
  return load<i32>(REL_DESC_PTR + (<usize>relId) * 32 + 12);
}

@inline
export function relL2Base(relId: i32): i32 {
  return load<i32>(REL_DESC_PTR + (<usize>relId) * 32 + 20);
}

@inline
export function getLevelKey(relId: i32, depth: i32, pos: i32): u32 {
  if (depth == 0) {
    return load<u32>(L0_KEYS_PTR + ((<usize>(relL0Base(relId) + pos)) << 2));
  } else if (depth == 1) {
    return load<u32>(L1_KEYS_PTR + ((<usize>(relL1Base(relId) + pos)) << 2));
  }
  return load<u32>(L2_KEYS_PTR + ((<usize>(relL2Base(relId) + pos)) << 2));
}

@inline
export function getChildStart(relId: i32, depth: i32, pos: i32): i32 {
  if (depth == 0) {
    return load<i32>(L0_PTRS_PTR + ((<usize>(relL0Base(relId) + pos)) << 2));
  }
  return load<i32>(L1_PTRS_PTR + ((<usize>(relL1Base(relId) + pos)) << 2));
}

@inline
export function getChildEnd(relId: i32, depth: i32, pos: i32): i32 {
  if (depth == 0) {
    return load<i32>(L0_PTRS_PTR + ((<usize>(relL0Base(relId) + pos + 1)) << 2));
  }
  return load<i32>(L1_PTRS_PTR + ((<usize>(relL1Base(relId) + pos + 1)) << 2));
}

// SIMD128-assisted galloping (exponential + binary) search for first key >= target in [pos, end)
export function gallopSeek(relId: i32, depth: i32, pos: i32, end: i32, target: u32): i32 {
  if (pos >= end) return end;

  const baseIdx = depth == 0
    ? relL0Base(relId)
    : (depth == 1 ? relL1Base(relId) : relL2Base(relId));
  const keysPtr = depth == 0 ? L0_KEYS_PTR : (depth == 1 ? L1_KEYS_PTR : L2_KEYS_PTR);

  let cur = pos;
  if (load<u32>(keysPtr + ((<usize>(baseIdx + cur)) << 2)) >= target) {
    return cur;
  }

  // Fast SIMD128 4-lane linear scan for small offsets (saves exponential overhead on dense runs)
  const targetVec = i32x4.splat(<i32>target);

  if (cur + 4 <= end) {
    const v = v128.load(keysPtr + ((<usize>(baseIdx + cur)) << 2));
    const ltMask = i32x4.bitmask(i32x4.lt_u(v, targetVec));
    if (ltMask != 0xF) {
      // First lane >= target is within [cur, cur + 3]
      return cur + ctz(~ltMask & 0xF);
    }
    cur += 4;
  }

  // Exponential gallop
  let step: i32 = 4;
  let prev = cur - 1;
  while (cur < end && load<u32>(keysPtr + ((<usize>(baseIdx + cur)) << 2)) < target) {
    prev = cur;
    const next = cur + step;
    cur = next < end ? next : end;
    step <<= 1;
  }

  // Binary search in (prev, cur)
  let lo = prev + 1;
  let hi = cur;
  while (lo < hi) {
    const mid = lo + ((hi - lo) >> 1);
    if (load<u32>(keysPtr + ((<usize>(baseIdx + mid)) << 2)) < target) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return lo;
}
