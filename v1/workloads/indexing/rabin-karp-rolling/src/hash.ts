// Dual-modulus polynomial rolling hash with streaming ring-buffer state per pattern length.

export const MOD1: u64 = 1000000007;
export const MOD2: u64 = 1000000009;
export const BASE1: u64 = 257;
export const BASE2: u64 = 263;

export const MAX_GROUPS: i32 = 8;
export const MAX_WIN_LEN: i32 = 64;

// Per-group state (32 bytes):
// +0: len (u32), +4: filled (u32), +8: head (u32), +12: pad (u32)
// +16: h1 (u64), +24: h2 (u64)
const GROUP_STATE_STRIDE: usize = 32;
const GROUP_STATE_PTR: usize = memory.data(8 * 32);

// Precomputed powers pow1 = BASE1^(len-1) % MOD1, pow2 = BASE2^(len-1) % MOD2 (16 bytes per group)
const GROUP_POW_STRIDE: usize = 16;
const GROUP_POW_PTR: usize = memory.data(8 * 16);

// Ring buffers: MAX_GROUPS * MAX_WIN_LEN bytes
const RING_BUF_PTR: usize = memory.data(8 * 64);

export let numGroups: i32 = 0;

function powMod(base: u64, exp: u32, mod: u64): u64 {
  let res: u64 = 1;
  let b: u64 = base % mod;
  let e: u32 = exp;
  while (e > 0) {
    if ((e & 1) != 0) {
      res = (res * b) % mod;
    }
    b = (b * b) % mod;
    e >>= 1;
  }
  return res;
}

export function resetRollingGroups(): void {
  numGroups = 0;
  for (let i: usize = 0; i < <usize>(MAX_GROUPS * 32); i++) {
    store<u8>(GROUP_STATE_PTR + i, 0);
  }
  for (let i: usize = 0; i < <usize>(MAX_GROUPS * 16); i++) {
    store<u8>(GROUP_POW_PTR + i, 0);
  }
  for (let i: usize = 0; i < <usize>(MAX_GROUPS * MAX_WIN_LEN); i++) {
    store<u8>(RING_BUF_PTR + i, 0);
  }
}

export function registerRollingGroup(len: u32): i32 {
  for (let g: i32 = 0; g < numGroups; g++) {
    const ptr = GROUP_STATE_PTR + <usize>g * GROUP_STATE_STRIDE;
    if (load<u32>(ptr) == len) return g;
  }
  if (numGroups >= MAX_GROUPS || len == 0 || len > <u32>MAX_WIN_LEN) return -1;
  const g = numGroups;
  numGroups += 1;
  const ptr = GROUP_STATE_PTR + <usize>g * GROUP_STATE_STRIDE;
  store<u32>(ptr, len);
  store<u32>(ptr + 4, 0);
  store<u32>(ptr + 8, 0);
  store<u64>(ptr + 16, 0);
  store<u64>(ptr + 24, 0);

  const pPtr = GROUP_POW_PTR + <usize>g * GROUP_POW_STRIDE;
  store<u64>(pPtr, powMod(BASE1, len - 1, MOD1));
  store<u64>(pPtr + 8, powMod(BASE2, len - 1, MOD2));
  return g;
}

export function resetStreamCursors(): void {
  for (let g: i32 = 0; g < numGroups; g++) {
    const ptr = GROUP_STATE_PTR + <usize>g * GROUP_STATE_STRIDE;
    store<u32>(ptr + 4, 0);
    store<u32>(ptr + 8, 0);
    store<u64>(ptr + 16, 0);
    store<u64>(ptr + 24, 0);
  }
}

export function computeDualHash(bufPtr: usize, len: u32): u64 {
  let h1: u64 = 0;
  let h2: u64 = 0;
  for (let i: u32 = 0; i < len; i++) {
    const c = <u64>load<u8>(bufPtr + <usize>i) + 1;
    h1 = (h1 * BASE1 + c) % MOD1;
    h2 = (h2 * BASE2 + c) % MOD2;
  }
  return (h1 << 32) | h2;
}

@inline
export function groupLen(g: i32): u32 {
  return load<u32>(GROUP_STATE_PTR + <usize>g * GROUP_STATE_STRIDE);
}

@inline
export function groupFilled(g: i32): u32 {
  return load<u32>(GROUP_STATE_PTR + <usize>g * GROUP_STATE_STRIDE + 4);
}

@inline
export function groupHead(g: i32): u32 {
  return load<u32>(GROUP_STATE_PTR + <usize>g * GROUP_STATE_STRIDE + 8);
}

@inline
export function groupRingPtr(g: i32): usize {
  return RING_BUF_PTR + <usize>g * <usize>MAX_WIN_LEN;
}

// Feed one byte into rolling group g; returns packed (h1 << 32) | h2 once window is full, else 0.
export function rollGroupByte(g: i32, byteVal: u8): u64 {
  const ptr = GROUP_STATE_PTR + <usize>g * GROUP_STATE_STRIDE;
  const len = load<u32>(ptr);
  let filled = load<u32>(ptr + 4);
  let head = load<u32>(ptr + 8);
  let h1 = load<u64>(ptr + 16);
  let h2 = load<u64>(ptr + 24);

  const ring = RING_BUF_PTR + <usize>g * <usize>MAX_WIN_LEN;
  const cNew = <u64>byteVal + 1;

  if (filled < len) {
    store<u8>(ring + <usize>filled, byteVal);
    h1 = (h1 * BASE1 + cNew) % MOD1;
    h2 = (h2 * BASE2 + cNew) % MOD2;
    filled += 1;
    store<u32>(ptr + 4, filled);
    store<u64>(ptr + 16, h1);
    store<u64>(ptr + 24, h2);
    if (filled < len) return 0;
    return (h1 << 32) | h2;
  }

  const oldByte = load<u8>(ring + <usize>head);
  store<u8>(ring + <usize>head, byteVal);
  head += 1;
  if (head >= len) head = 0;

  const cOld = <u64>oldByte + 1;
  const pPtr = GROUP_POW_PTR + <usize>g * GROUP_POW_STRIDE;
  const pow1 = load<u64>(pPtr);
  const pow2 = load<u64>(pPtr + 8);

  const sub1 = (cOld * pow1) % MOD1;
  const sub2 = (cOld * pow2) % MOD2;

  h1 = ((h1 + MOD1 - sub1) * BASE1 + cNew) % MOD1;
  h2 = ((h2 + MOD2 - sub2) * BASE2 + cNew) % MOD2;

  store<u32>(ptr + 8, head);
  store<u64>(ptr + 16, h1);
  store<u64>(ptr + 24, h2);
  return (h1 << 32) | h2;
}
