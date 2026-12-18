// Static-buffer Vitter Algorithm R (uniform) & Efraimidis-Spirakis A-Res (weighted) reservoir sampler.

import { prngNextBounded, prngNextUnitOpen01 } from "./prng";

export const MAX_RESERVOIR_K: i32 = 256;

// Uniform entry layout (16 bytes): rowId (u32), group (u32), value (i64)
export const UNIFORM_STRIDE: usize = 16;
export const UNIFORM_BUF_PTR: usize = memory.data(256 * 16);

// Weighted A-Res min-heap entry layout (24 bytes): keyLog (f64), value (i64), rowId (u32), group (u32)
export const WEIGHTED_STRIDE: usize = 24;
export const WEIGHTED_BUF_PTR: usize = memory.data(256 * 24);

let uK: i32 = 0;
let uSeen: u64 = 0;
export let uFilled: i32 = 0;

let wK: i32 = 0;
export let wFilled: i32 = 0;
export let wReplacements: u64 = 0;

@inline
function setUniformSlot(idx: i32, rowId: u32, group: u32, val: i64): void {
  const ptr = UNIFORM_BUF_PTR + <usize>idx * UNIFORM_STRIDE;
  store<u32>(ptr, rowId);
  store<u32>(ptr + 4, group);
  store<i64>(ptr + 8, val);
}

@inline
function getWeightedKey(idx: i32): f64 {
  return load<f64>(WEIGHTED_BUF_PTR + <usize>idx * WEIGHTED_STRIDE);
}

@inline
function setWeightedSlot(idx: i32, keyLog: f64, val: i64, rowId: u32, group: u32): void {
  const ptr = WEIGHTED_BUF_PTR + <usize>idx * WEIGHTED_STRIDE;
  store<f64>(ptr, keyLog);
  store<i64>(ptr + 8, val);
  store<u32>(ptr + 16, rowId);
  store<u32>(ptr + 20, group);
}

@inline
function swapWeightedSlots(a: i32, b: i32): void {
  const pa = WEIGHTED_BUF_PTR + <usize>a * WEIGHTED_STRIDE;
  const pb = WEIGHTED_BUF_PTR + <usize>b * WEIGHTED_STRIDE;
  const ka = load<f64>(pa);
  const va = load<i64>(pa + 8);
  const ra = load<u32>(pa + 16);
  const ga = load<u32>(pa + 20);

  store<f64>(pa, load<f64>(pb));
  store<i64>(pa + 8, load<i64>(pb + 8));
  store<u32>(pa + 16, load<u32>(pb + 16));
  store<u32>(pa + 20, load<u32>(pb + 20));

  store<f64>(pb, ka);
  store<i64>(pb + 8, va);
  store<u32>(pb + 16, ra);
  store<u32>(pb + 20, ga);
}

export function uniformReset(k: i32): void {
  uK = k > MAX_RESERVOIR_K ? MAX_RESERVOIR_K : k;
  uSeen = 0;
  uFilled = 0;
}

export function uniformFeed(rowId: u32, group: u32, val: i64): void {
  const idx = uSeen;
  uSeen = idx + 1;
  if (uFilled < uK) {
    setUniformSlot(uFilled, rowId, group, val);
    uFilled += 1;
    return;
  }
  const j = prngNextBounded(idx + 1);
  if (j < <u64>uK) {
    setUniformSlot(<i32>j, rowId, group, val);
  }
}

function siftUp(idx: i32): void {
  let cur = idx;
  while (cur > 0) {
    const parent = (cur - 1) >> 1;
    if (getWeightedKey(cur) < getWeightedKey(parent)) {
      swapWeightedSlots(cur, parent);
      cur = parent;
    } else {
      break;
    }
  }
}

function siftDown(idx: i32): void {
  let cur = idx;
  const n = wFilled;
  while (true) {
    const left = (cur << 1) + 1;
    if (left >= n) break;
    const right = left + 1;
    let smallest = left;
    if (right < n && getWeightedKey(right) < getWeightedKey(left)) {
      smallest = right;
    }
    if (getWeightedKey(smallest) < getWeightedKey(cur)) {
      swapWeightedSlots(cur, smallest);
      cur = smallest;
    } else {
      break;
    }
  }
}

export function weightedReset(k: i32): void {
  wK = k > MAX_RESERVOIR_K ? MAX_RESERVOIR_K : k;
  wFilled = 0;
  wReplacements = 0;
}

export function weightedFeed(rowId: u32, group: u32, val: i64, weight: f64): void {
  if (weight <= 0.0) return;
  const u = prngNextUnitOpen01();
  const keyLog = Math.log(u) / weight;

  if (wFilled < wK) {
    const idx = wFilled;
    setWeightedSlot(idx, keyLog, val, rowId, group);
    wFilled += 1;
    siftUp(idx);
    return;
  }

  if (keyLog > getWeightedKey(0)) {
    setWeightedSlot(0, keyLog, val, rowId, group);
    siftDown(0);
    wReplacements += 1;
  }
}

export function weightedVerifyHeap(): bool {
  for (let i: i32 = 1; i < wFilled; i++) {
    const parent = (i - 1) >> 1;
    if (getWeightedKey(parent) > getWeightedKey(i)) return false;
  }
  return true;
}
