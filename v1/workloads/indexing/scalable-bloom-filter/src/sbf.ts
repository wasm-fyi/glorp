// Almeida geometrically tightening Scalable Bloom Filter over static arenas.

import { hashKeyPair } from "./hash";

export const MAX_SLICES: i32 = 16;
export const BITSET_WORDS_CAP: u32 = 16384; // 128 KB bitset arena (1,048,576 bits)
const BITSET_ARENA_PTR: usize = memory.data(16384 * 8);

// Slice descriptor (32 bytes):
// +0: wordOff (u32), +4: mBits (u32), +8: nCap (u32), +12: nCount (u32)
// +16: kHashes (u32), +20: pPpm (u32), +24: bitsSet (u32), +28: pad (u32)
const SLICE_STRIDE: usize = 32;
const SLICES_PTR: usize = memory.data(16 * 32);
const HASH_PAIR_PTR: usize = memory.data(16);

export let numSlices: i32 = 0;
export let totalWordsUsed: u32 = 0;
export let totalInserted: u32 = 0;
let curTightenNum: u32 = 1;
let curTightenDen: u32 = 2;
let curP: f64 = 0.02;

// ln(2) = 0.6931471805599453, 1 / ln(2) = 1.4426950408889634
const INV_LN2: f64 = 1.4426950408889634;

function ceilPos(x: f64): u32 {
  const i = <u32>x;
  return <f64>i < x ? i + 1 : i;
}

function appendSlice(cap: u32, pTarget: f64): bool {
  if (numSlices >= MAX_SLICES) return false;

  // k_i = ceil(log2(1 / p_i))
  let k: u32 = 1;
  let invP: f64 = 1.0 / pTarget;
  let pow2: f64 = 2.0;
  while (pow2 < invP && k < 30) {
    pow2 *= 2.0;
    k += 1;
  }

  // Optimal bit count for fill ratio <= 0.5: m = ceil(n * k / ln(2))
  let mBits = ceilPos(<f64>cap * <f64>k * INV_LN2);
  if (mBits < 64) mBits = 64;
  const words = (mBits + 63) >> 6;
  mBits = words << 6;

  if (totalWordsUsed + words > BITSET_WORDS_CAP) return false;

  const sIdx = numSlices;
  numSlices += 1;
  const ptr = SLICES_PTR + <usize>sIdx * SLICE_STRIDE;
  store<u32>(ptr, totalWordsUsed);
  store<u32>(ptr + 4, mBits);
  store<u32>(ptr + 8, cap);
  store<u32>(ptr + 12, 0);
  store<u32>(ptr + 16, k);
  store<u32>(ptr + 20, <u32>(pTarget * 1000000.0 + 0.5));
  store<u32>(ptr + 24, 0);

  for (let w: u32 = 0; w < words; w++) {
    store<u64>(BITSET_ARENA_PTR + <usize>(totalWordsUsed + w) * 8, 0);
  }
  totalWordsUsed += words;
  return true;
}

export function sbfInit(n0: u32, p0: f64, tightenNum: u32, tightenDen: u32): bool {
  numSlices = 0;
  totalWordsUsed = 0;
  totalInserted = 0;
  curTightenNum = tightenNum;
  curTightenDen = tightenDen;
  curP = p0;
  return appendSlice(n0, curP);
}

function sliceContainsPair(sIdx: i32, h1: u64, h2: u64): bool {
  const ptr = SLICES_PTR + <usize>sIdx * SLICE_STRIDE;
  const wordOff = load<u32>(ptr);
  const mBits = <u64>load<u32>(ptr + 4);
  const k = load<u32>(ptr + 16);

  for (let j: u32 = 0; j < k; j++) {
    const bitIdx = (h1 + <u64>j * h2) % mBits;
    const wordIdx = wordOff + <u32>(bitIdx >> 6);
    const mask: u64 = <u64>1 << <u32>(bitIdx & 63);
    if ((load<u64>(BITSET_ARENA_PTR + <usize>wordIdx * 8) & mask) == 0) {
      return false;
    }
  }
  return true;
}

export function sbfContains(keyPtr: usize, keyLen: u32): bool {
  hashKeyPair(keyPtr, keyLen, HASH_PAIR_PTR);
  const h1 = load<u64>(HASH_PAIR_PTR);
  const h2 = load<u64>(HASH_PAIR_PTR + 8);
  // Query newest-to-oldest slice (Almeida optimal order)
  for (let s: i32 = numSlices - 1; s >= 0; s--) {
    if (sliceContainsPair(s, h1, h2)) return true;
  }
  return false;
}

export function sbfInsert(keyPtr: usize, keyLen: u32): bool {
  hashKeyPair(keyPtr, keyLen, HASH_PAIR_PTR);
  const h1 = load<u64>(HASH_PAIR_PTR);
  const h2 = load<u64>(HASH_PAIR_PTR + 8);

  for (let s: i32 = numSlices - 1; s >= 0; s--) {
    if (sliceContainsPair(s, h1, h2)) return true;
  }

  let active = numSlices - 1;
  let ptr = SLICES_PTR + <usize>active * SLICE_STRIDE;
  const nCap = load<u32>(ptr + 8);
  const nCount = load<u32>(ptr + 12);

  if (nCount >= nCap) {
    curP = curP * (<f64>curTightenNum / <f64>curTightenDen);
    if (!appendSlice(nCap << 1, curP)) return false;
    active = numSlices - 1;
    ptr = SLICES_PTR + <usize>active * SLICE_STRIDE;
  }

  const wordOff = load<u32>(ptr);
  const mBits = <u64>load<u32>(ptr + 4);
  const k = load<u32>(ptr + 16);
  let bitsSet = load<u32>(ptr + 24);

  for (let j: u32 = 0; j < k; j++) {
    const bitIdx = (h1 + <u64>j * h2) % mBits;
    const wordAddr = BITSET_ARENA_PTR + <usize>(wordOff + <u32>(bitIdx >> 6)) * 8;
    const mask: u64 = <u64>1 << <u32>(bitIdx & 63);
    const oldWord = load<u64>(wordAddr);
    if ((oldWord & mask) == 0) {
      store<u64>(wordAddr, oldWord | mask);
      bitsSet += 1;
    }
  }

  store<u32>(ptr + 12, load<u32>(ptr + 12) + 1);
  store<u32>(ptr + 24, bitsSet);
  totalInserted += 1;
  return true;
}

@inline export function sliceWordOff(s: i32): u32 { return load<u32>(SLICES_PTR + <usize>s * SLICE_STRIDE); }
@inline export function sliceMBits(s: i32): u32 { return load<u32>(SLICES_PTR + <usize>s * SLICE_STRIDE + 4); }
@inline export function sliceCap(s: i32): u32 { return load<u32>(SLICES_PTR + <usize>s * SLICE_STRIDE + 8); }
@inline export function sliceCount(s: i32): u32 { return load<u32>(SLICES_PTR + <usize>s * SLICE_STRIDE + 12); }
@inline export function sliceK(s: i32): u32 { return load<u32>(SLICES_PTR + <usize>s * SLICE_STRIDE + 16); }
@inline export function sliceBitsSet(s: i32): u32 { return load<u32>(SLICES_PTR + <usize>s * SLICE_STRIDE + 24); }
