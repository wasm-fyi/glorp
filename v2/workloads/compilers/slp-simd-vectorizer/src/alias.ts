// Memory dependence analyzer & consecutive 4-lane store seed discovery.

import {
  MAX_INSTS,
  OP_LOAD_F32,
  OP_LOAD_I32,
  OP_STORE_F32,
  OP_STORE_I32,
  getImm0,
  getImm1,
  getOp,
  irLen,
  isScalarLoad,
  isScalarStore,
} from "./ir";

export const MAX_SEEDS: i32 = 256;

// Discovered 4-lane consecutive store seeds: 4 * i32 = 16 bytes each (s0, s1, s2, s3)
const SEED_BUF_RAW: usize = memory.data(MAX_SEEDS * 16 + 16);
export const SEED_BUF: usize = (SEED_BUF_RAW + 15) & ~15;
export let seedCount: i32 = 0;

// Scratch buffer for sorting store indices
const STORE_LIST_RAW: usize = memory.data(MAX_INSTS * 4 + 16);
const STORE_LIST: usize = (STORE_LIST_RAW + 15) & ~15;
const USED_STORE_RAW: usize = memory.data(MAX_INSTS + 16);
const USED_STORE: usize = (USED_STORE_RAW + 15) & ~15;

@inline
export function getSeedLane(seedIdx: i32, lane: i32): i32 {
  return load<i32>(SEED_BUF + (<usize>seedIdx << 4) + (<usize>lane << 2));
}

/**
 * Checks whether moving instructions in [minIdx..maxIdx] together violates any
 * memory dependence (RAW/WAR/WAW) with another instruction touching the same base+offset.
 */
export function hasMemoryHazardBetween(
  bank: i32,
  s0: i32,
  s1: i32,
  s2: i32,
  s3: i32
): bool {
  let minIdx = s0;
  if (s1 < minIdx) minIdx = s1;
  if (s2 < minIdx) minIdx = s2;
  if (s3 < minIdx) minIdx = s3;

  let maxIdx = s0;
  if (s1 > maxIdx) maxIdx = s1;
  if (s2 > maxIdx) maxIdx = s2;
  if (s3 > maxIdx) maxIdx = s3;

  const base = getImm0(bank, s0);
  const offMin = getImm1(bank, s0);
  const offMax = getImm1(bank, s3) + 4;

  for (let i = minIdx + 1; i < maxIdx; i++) {
    if (i == s0 || i == s1 || i == s2 || i == s3) continue;
    const op = getOp(bank, i);
    if (isScalarLoad(op) || isScalarStore(op)) {
      const b = getImm0(bank, i);
      if (b == base) {
        const off = getImm1(bank, i);
        if (off >= offMin && off < offMax) {
          return true;
        }
      }
    }
  }
  return false;
}

/**
 * Checks whether a 4-lane load bundle [l0,l1,l2,l3] has any intervening store hazard
 * writing to the same [base, offset] range between the earliest and latest load.
 */
export function hasLoadBundleHazard(
  bank: i32,
  l0: i32,
  l1: i32,
  l2: i32,
  l3: i32,
  anchorIdx: i32
): bool {
  let minIdx = l0;
  if (l1 < minIdx) minIdx = l1;
  if (l2 < minIdx) minIdx = l2;
  if (l3 < minIdx) minIdx = l3;

  let maxIdx = anchorIdx;
  if (l0 > maxIdx) maxIdx = l0;
  if (l1 > maxIdx) maxIdx = l1;
  if (l2 > maxIdx) maxIdx = l2;
  if (l3 > maxIdx) maxIdx = l3;

  const base = getImm0(bank, l0);
  let offMin = getImm1(bank, l0);
  let offMax = offMin;
  const o1 = getImm1(bank, l1);
  const o2 = getImm1(bank, l2);
  const o3 = getImm1(bank, l3);
  if (o1 < offMin) offMin = o1;
  if (o2 < offMin) offMin = o2;
  if (o3 < offMin) offMin = o3;
  if (o1 > offMax) offMax = o1;
  if (o2 > offMax) offMax = o2;
  if (o3 > offMax) offMax = o3;

  for (let i = minIdx + 1; i < maxIdx; i++) {
    const op = getOp(bank, i);
    if (isScalarStore(op)) {
      if (getImm0(bank, i) == base) {
        const off = getImm1(bank, i);
        if (off >= offMin && off <= offMax) {
          return true;
        }
      }
    }
  }
  return false;
}

/**
 * Discovers consecutive 4-lane store seeds (4 contiguous 4-byte i32 or f32 stores
 * to the same base pointer) in bank `bank`, sorted by (base, offset) within safe
 * dependency windows.
 */
export function discoverStoreSeeds(bank: i32): i32 {
  seedCount = 0;
  const n = irLen(bank);
  let numStores: i32 = 0;

  for (let i: i32 = 0; i < n; i++) {
    store<u8>(USED_STORE + <usize>i, 0);
    const op = getOp(bank, i);
    if (op == OP_STORE_I32 || op == OP_STORE_F32) {
      store<i32>(STORE_LIST + (<usize>numStores << 2), i);
      numStores++;
    }
  }

  // Insertion sort stores by (baseId, op, byteOffset, instId)
  for (let i: i32 = 1; i < numStores; i++) {
    const key = load<i32>(STORE_LIST + (<usize>i << 2));
    const kb = getImm0(bank, key);
    const ko = getOp(bank, key);
    const koff = getImm1(bank, key);
    let j = i - 1;
    while (j >= 0) {
      const cur = load<i32>(STORE_LIST + (<usize>j << 2));
      const cb = getImm0(bank, cur);
      const co = getOp(bank, cur);
      const coff = getImm1(bank, cur);
      let greater = false;
      if (cb > kb) greater = true;
      else if (cb == kb && co > ko) greater = true;
      else if (cb == kb && co == ko && coff > koff) greater = true;
      else if (cb == kb && co == ko && coff == koff && cur > key) greater = true;
      if (!greater) break;
      store<i32>(STORE_LIST + (<usize>(j + 1) << 2), cur);
      j--;
    }
    store<i32>(STORE_LIST + (<usize>(j + 1) << 2), key);
  }

  // Greedily match runs of 4 consecutive +4 byte stores
  for (let i: i32 = 0; i + 3 < numStores; i++) {
    const s0 = load<i32>(STORE_LIST + (<usize>i << 2));
    if (load<u8>(USED_STORE + <usize>s0) != 0) continue;

    const base = getImm0(bank, s0);
    const op = getOp(bank, s0);
    const off0 = getImm1(bank, s0);

    let s1: i32 = -1;
    let s2: i32 = -1;
    let s3: i32 = -1;

    for (let j = i + 1; j < numStores; j++) {
      const cand = load<i32>(STORE_LIST + (<usize>j << 2));
      if (load<u8>(USED_STORE + <usize>cand) != 0) continue;
      if (getImm0(bank, cand) != base || getOp(bank, cand) != op) break;
      const off = getImm1(bank, cand);
      if (s1 < 0 && off == off0 + 4) {
        s1 = cand;
      } else if (s1 >= 0 && s2 < 0 && off == off0 + 8) {
        s2 = cand;
      } else if (s2 >= 0 && s3 < 0 && off == off0 + 12) {
        s3 = cand;
        break;
      } else if (off > off0 + 12) {
        break;
      }
    }

    if (s1 >= 0 && s2 >= 0 && s3 >= 0) {
      if (!hasMemoryHazardBetween(bank, s0, s1, s2, s3) && seedCount < MAX_SEEDS) {
        const ptr = SEED_BUF + (<usize>seedCount << 4);
        store<i32>(ptr, s0);
        store<i32>(ptr + 4, s1);
        store<i32>(ptr + 8, s2);
        store<i32>(ptr + 12, s3);
        seedCount++;
        store<u8>(USED_STORE + <usize>s0, 1);
        store<u8>(USED_STORE + <usize>s1, 1);
        store<u8>(USED_STORE + <usize>s2, 1);
        store<u8>(USED_STORE + <usize>s3, 1);
      }
    }
  }
  return seedCount;
}
