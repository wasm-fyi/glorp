// Open-addressing pattern set keyed by dual-modulus rolling hash (h1, h2, len).

import { MAX_WIN_LEN, computeDualHash, groupHead, groupLen, groupRingPtr, registerRollingGroup } from "./hash";

export const PAT_ARENA_CAP: usize = 16384;
export const PAT_ARENA_PTR: usize = memory.data(16384);

export const TABLE_CAP: i32 = 1024; // power of two
// Slot layout (24 bytes):
// +0: h1 (u32), +4: h2 (u32), +8: patOff (u32), +12: len (u16), +14: patId (u16), +16: used (u8), +17: groupIdx (u8)
const SLOT_STRIDE: usize = 24;
const TABLE_PTR: usize = memory.data(1024 * 24);

export const MAX_PATTERNS: i32 = 256;
export const PAT_MATCH_CNT_PTR: usize = memory.data(256 * 4);

export let patArenaLen: usize = 0;
export let numPatterns: i32 = 0;
export let hashHitCount: u64 = 0;
export let exactMatchCount: u64 = 0;
export let singleModFalseHits: u64 = 0;
export let dualModFalseHits: u64 = 0;

@inline
function mixSlotIndex(h1: u32, h2: u32, len: u32): i32 {
  let x = (<u64>h1 << 32) | <u64>h2;
  x ^= <u64>len * 0x9E3779B97F4A7C15;
  x ^= x >> 30;
  x *= 0xBF58476D1CE4E5B9;
  x ^= x >> 27;
  return <i32>(x & <u64>(TABLE_CAP - 1));
}

export function resetPatternTable(): void {
  patArenaLen = 0;
  numPatterns = 0;
  hashHitCount = 0;
  exactMatchCount = 0;
  singleModFalseHits = 0;
  dualModFalseHits = 0;
  for (let i: usize = 0; i < <usize>TABLE_CAP * SLOT_STRIDE; i++) {
    store<u8>(TABLE_PTR + i, 0);
  }
  for (let i: i32 = 0; i < MAX_PATTERNS; i++) {
    store<u32>(PAT_MATCH_CNT_PTR + <usize>i * 4, 0);
  }
}

export function addPattern(srcPtr: usize, len: u32): i32 {
  if (numPatterns >= MAX_PATTERNS || len == 0 || len > <u32>MAX_WIN_LEN) return -1;
  if (patArenaLen + <usize>len > PAT_ARENA_CAP) return -1;

  const groupIdx = registerRollingGroup(len);
  if (groupIdx < 0) return -1;

  const patOff = <u32>patArenaLen;
  for (let i: u32 = 0; i < len; i++) {
    store<u8>(PAT_ARENA_PTR + patArenaLen + <usize>i, load<u8>(srcPtr + <usize>i));
  }
  patArenaLen += <usize>len;

  const packed = computeDualHash(srcPtr, len);
  const h1 = <u32>(packed >> 32);
  const h2 = <u32>(packed & 0xFFFFFFFF);
  const patId = numPatterns;
  numPatterns += 1;

  let slot = mixSlotIndex(h1, h2, len);
  for (let probe: i32 = 0; probe < TABLE_CAP; probe++) {
    const ptr = TABLE_PTR + <usize>slot * SLOT_STRIDE;
    if (load<u8>(ptr + 16) == 0) {
      store<u32>(ptr, h1);
      store<u32>(ptr + 4, h2);
      store<u32>(ptr + 8, patOff);
      store<u16>(ptr + 12, <u16>len);
      store<u16>(ptr + 14, <u16>patId);
      store<u8>(ptr + 16, 1);
      store<u8>(ptr + 17, <u8>groupIdx);
      return patId;
    }
    slot = (slot + 1) & (TABLE_CAP - 1);
  }
  return -1;
}

function ringEqualsPattern(g: i32, patOff: u32, len: u32): bool {
  const ring = groupRingPtr(g);
  const head = groupHead(g);
  const patBase = PAT_ARENA_PTR + <usize>patOff;
  for (let i: u32 = 0; i < len; i++) {
    let idx = head + i;
    if (idx >= len) idx -= len;
    if (load<u8>(ring + <usize>idx) != load<u8>(patBase + <usize>i)) {
      return false;
    }
  }
  return true;
}

// Probe open-addressing pattern set for group g with packed dual hash (h1 << 32) | h2.
// Returns XOR/mixed digest of matched pattern IDs at stream offset.
export function probeGroupMatches(g: i32, packedHash: u64, endPos: u32, digestAcc: u64): u64 {
  const len = groupLen(g);
  const h1 = <u32>(packedHash >> 32);
  const h2 = <u32>(packedHash & 0xFFFFFFFF);
  let slot = mixSlotIndex(h1, h2, len);
  let acc = digestAcc;

  for (let probe: i32 = 0; probe < TABLE_CAP; probe++) {
    const ptr = TABLE_PTR + <usize>slot * SLOT_STRIDE;
    if (load<u8>(ptr + 16) == 0) break;

    const slotLen = <u32>load<u16>(ptr + 12);
    const slotH1 = load<u32>(ptr);
    const slotH2 = load<u32>(ptr + 4);
    if (slotLen == len && slotH1 == h1) {
      if (slotH2 == h2) {
        hashHitCount += 1;
        const patOff = load<u32>(ptr + 8);
        const patId = <i32>load<u16>(ptr + 14);
        if (ringEqualsPattern(g, patOff, len)) {
          exactMatchCount += 1;
          const cntPtr = PAT_MATCH_CNT_PTR + <usize>patId * 4;
          store<u32>(cntPtr, load<u32>(cntPtr) + 1);
          const startPos = endPos + 1 - len;
          const event = (<u64>patId << 32) | <u64>startPos;
          acc = (acc ^ event) * 1099511628211;
        } else {
          dualModFalseHits += 1;
        }
      } else {
        singleModFalseHits += 1;
      }
    }
    slot = (slot + 1) & (TABLE_CAP - 1);
  }
  return acc;
}
