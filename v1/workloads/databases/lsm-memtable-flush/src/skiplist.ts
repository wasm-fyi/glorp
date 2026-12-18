export const MAX_LEVEL: i32 = 12;
export const MAX_NODES: i32 = 1536;
export const VAL_ARENA_CAP: u32 = 65536;

export const KIND_PUT: u8 = 0;
export const KIND_TOMBSTONE: u8 = 1;

// Node layout (72 bytes):
// 0..8   : key (u64)
// 8..16  : seq (u64)
// 16..20 : valOff (u32)
// 20..22 : valLen (u16)
// 22     : kind (u8)
// 23     : height (u8)
// 24..72 : next[12] (i32 * 12)
const NODE_STRIDE: i32 = 72;
const nodePool = memory.data(MAX_NODES * NODE_STRIDE);
const valArena = memory.data(VAL_ARENA_CAP);
const updateBuf = memory.data(MAX_LEVEL * 4);

let nodeCount: i32 = 0;
let valArenaPos: u32 = 0;
let curMaxLevel: i32 = 1;
let skipRng: u32 = 0x5A17C0DE;

@inline
function nodePtr(idx: i32): usize {
  return nodePool + <usize>idx * NODE_STRIDE;
}

@inline
export function nodeKey(idx: i32): u64 {
  return load<u64>(nodePtr(idx) + 0);
}

@inline
export function nodeSeq(idx: i32): u64 {
  return load<u64>(nodePtr(idx) + 8);
}

@inline
export function nodeValOff(idx: i32): u32 {
  return load<u32>(nodePtr(idx) + 16);
}

@inline
export function nodeValLen(idx: i32): u16 {
  return load<u16>(nodePtr(idx) + 20);
}

@inline
export function nodeKind(idx: i32): u8 {
  return load<u8>(nodePtr(idx) + 22);
}

@inline
export function nodeNext(idx: i32, lvl: i32): i32 {
  return load<i32>(nodePtr(idx) + 24 + <usize>lvl * 4);
}

@inline
function setNodeNext(idx: i32, lvl: i32, nxt: i32): void {
  store<i32>(nodePtr(idx) + 24 + <usize>lvl * 4, nxt);
}

@inline
export function memValuePtr(valOff: u32): usize {
  return valArena + <usize>valOff;
}

export function memReset(): void {
  nodeCount = 1; // index 0 is sentinel head
  valArenaPos = 0;
  curMaxLevel = 1;
  skipRng = 0x5A17C0DE;
  store<u64>(nodePtr(0) + 0, 0);
  store<u64>(nodePtr(0) + 8, 0);
  store<u32>(nodePtr(0) + 16, 0);
  store<u16>(nodePtr(0) + 20, 0);
  store<u8>(nodePtr(0) + 22, 0);
  store<u8>(nodePtr(0) + 23, <u8>MAX_LEVEL);
  for (let l: i32 = 0; l < MAX_LEVEL; l++) {
    setNodeNext(0, l, -1);
  }
}

function randomLevel(): i32 {
  let lvl: i32 = 1;
  let x = skipRng;
  while (lvl < MAX_LEVEL) {
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    if ((x & 3) != 0) break;
    lvl++;
  }
  skipRng = x;
  return lvl;
}

@inline
function compareNodeKeySeq(idx: i32, key: u64, seq: u64): i32 {
  const nk = nodeKey(idx);
  if (nk < key) return -1;
  if (nk > key) return 1;
  const ns = nodeSeq(idx);
  if (ns > seq) return -1; // higher seq comes FIRST
  if (ns < seq) return 1;
  return 0;
}

export function memInsert(key: u64, seq: u64, kind: u8, valSrc: usize, valLen: u16): bool {
  if (nodeCount >= MAX_NODES) return false;

  let cur: i32 = 0;
  for (let l = curMaxLevel - 1; l >= 0; l--) {
    let nxt = nodeNext(cur, l);
    while (nxt != -1 && compareNodeKeySeq(nxt, key, seq) < 0) {
      cur = nxt;
      nxt = nodeNext(cur, l);
    }
    store<i32>(updateBuf + <usize>l * 4, cur);
  }

  // Check exact (key, seq) collision (update in place if identical)
  let cand = nodeNext(cur, 0);
  if (cand != -1 && nodeKey(cand) == key && nodeSeq(cand) == seq) {
    return true;
  }

  let lvl = randomLevel();
  if (lvl > curMaxLevel) {
    for (let l = curMaxLevel; l < lvl; l++) {
      store<i32>(updateBuf + <usize>l * 4, 0);
    }
    curMaxLevel = lvl;
  }

  let voff: u32 = 0;
  if (kind == KIND_PUT && valLen > 0) {
    if (valArenaPos + <u32>valLen > VAL_ARENA_CAP) return false;
    voff = valArenaPos;
    const dst = valArena + <usize>voff;
    for (let i: u32 = 0; i < <u32>valLen; i++) {
      store<u8>(dst + i, load<u8>(valSrc + i));
    }
    valArenaPos += <u32>valLen;
  }

  const newIdx = nodeCount++;
  const p = nodePtr(newIdx);
  store<u64>(p + 0, key);
  store<u64>(p + 8, seq);
  store<u32>(p + 16, voff);
  store<u16>(p + 20, kind == KIND_PUT ? valLen : 0);
  store<u8>(p + 22, kind);
  store<u8>(p + 23, <u8>lvl);

  for (let l: i32 = 0; l < lvl; l++) {
    const prev = load<i32>(updateBuf + <usize>l * 4);
    setNodeNext(newIdx, l, nodeNext(prev, l));
    setNodeNext(prev, l, newIdx);
  }
  return true;
}

export function memGet(key: u64): i32 {
  let cur: i32 = 0;
  for (let l = curMaxLevel - 1; l >= 0; l--) {
    let nxt = nodeNext(cur, l);
    while (nxt != -1 && nodeKey(nxt) < key) {
      cur = nxt;
      nxt = nodeNext(cur, l);
    }
  }
  const cand = nodeNext(cur, 0);
  if (cand != -1 && nodeKey(cand) == key) {
    return cand; // caller checks nodeKind(cand)
  }
  return -1;
}

export function memFirstNode(): i32 {
  return nodeNext(0, 0);
}

export function memNextNode(idx: i32): i32 {
  return nodeNext(idx, 0);
}

export function memNodeCount(): i32 {
  return nodeCount - 1;
}
