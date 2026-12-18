import {
  KIND_PUT,
  memFirstNode,
  memNextNode,
  memValuePtr,
  nodeKey,
  nodeKind,
  nodeSeq,
  nodeValLen,
  nodeValOff
} from "./skiplist";

export const BLOCK_SIZE: u32 = 4096;
export const MAX_RUNS: i32 = 5; // 0..3 = L0 runs, 4 = compacted L1 run
export const RUN_DATA_CAP: u32 = 98304; // 24 * 4KB blocks per run
export const MAX_FENCES: i32 = 32;
export const ENTRY_HDR_SIZE: u32 = 19; // key(8) + seq(8) + kind(1) + valLen(2)

// Fence entry layout (32 bytes):
// 0..8   : firstKey (u64)
// 8..16  : lastKey (u64)
// 16..20 : blockOffset (u32)
// 20..24 : blockBytesUsed (u32)
// 24..28 : entryCount (u32)
const FENCE_STRIDE: i32 = 32;

// Per-run metadata (16 bytes):
// 0..4   : numBlocks (u32)
// 4..8   : totalEntries (u32)
// 8..12  : totalBytes (u32)
// 12..16 : tombstoneCount (u32)
const RUN_META_STRIDE: i32 = 16;

const runDataPool = memory.data(MAX_RUNS * RUN_DATA_CAP);
const fencePool = memory.data(MAX_RUNS * MAX_FENCES * FENCE_STRIDE);
const runMetaPool = memory.data(MAX_RUNS * RUN_META_STRIDE);

@inline
export function sstDataPtr(runId: i32): usize {
  return runDataPool + <usize>runId * <usize>RUN_DATA_CAP;
}

@inline
function fencePtr(runId: i32, blkIdx: u32): usize {
  return fencePool + (<usize>runId * <usize>MAX_FENCES + <usize>blkIdx) * FENCE_STRIDE;
}

@inline
function metaPtr(runId: i32): usize {
  return runMetaPool + <usize>runId * RUN_META_STRIDE;
}

@inline
export function sstNumBlocks(runId: i32): u32 {
  return load<u32>(metaPtr(runId) + 0);
}

@inline
export function sstTotalEntries(runId: i32): u32 {
  return load<u32>(metaPtr(runId) + 4);
}

@inline
export function sstTotalBytes(runId: i32): u32 {
  return load<u32>(metaPtr(runId) + 8);
}

@inline
export function sstTombstones(runId: i32): u32 {
  return load<u32>(metaPtr(runId) + 12);
}

@inline
export function fenceFirstKey(runId: i32, blkIdx: u32): u64 {
  return load<u64>(fencePtr(runId, blkIdx) + 0);
}

@inline
export function fenceLastKey(runId: i32, blkIdx: u32): u64 {
  return load<u64>(fencePtr(runId, blkIdx) + 8);
}

@inline
export function fenceBlockOffset(runId: i32, blkIdx: u32): u32 {
  return load<u32>(fencePtr(runId, blkIdx) + 16);
}

@inline
export function fenceBlockLen(runId: i32, blkIdx: u32): u32 {
  return load<u32>(fencePtr(runId, blkIdx) + 20);
}

@inline
export function fenceEntryCount(runId: i32, blkIdx: u32): u32 {
  return load<u32>(fencePtr(runId, blkIdx) + 24);
}

// Streaming SSTable writer state
let wRunId: i32 = 0;
let wBlkIdx: u32 = 0;
let wBlkPos: u32 = 0;
let wBlkEntries: u32 = 0;
let wBlkFirstKey: u64 = 0;
let wBlkLastKey: u64 = 0;
let wTotalEntries: u32 = 0;
let wTombstones: u32 = 0;

export function sstWriterBegin(runId: i32): void {
  wRunId = runId;
  wBlkIdx = 0;
  wBlkPos = 0;
  wBlkEntries = 0;
  wBlkFirstKey = 0;
  wBlkLastKey = 0;
  wTotalEntries = 0;
  wTombstones = 0;
  const mp = metaPtr(runId);
  store<u32>(mp + 0, 0);
  store<u32>(mp + 4, 0);
  store<u32>(mp + 8, 0);
  store<u32>(mp + 12, 0);
}

function flushCurrentBlock(): void {
  if (wBlkEntries == 0) return;
  const blkOff = wBlkIdx * BLOCK_SIZE;
  const base = sstDataPtr(wRunId) + <usize>blkOff;
  // Zero-pad remainder of 4KB block for deterministic checksums
  for (let i = wBlkPos; i < BLOCK_SIZE; i++) {
    store<u8>(base + <usize>i, 0);
  }
  const fp = fencePtr(wRunId, wBlkIdx);
  store<u64>(fp + 0, wBlkFirstKey);
  store<u64>(fp + 8, wBlkLastKey);
  store<u32>(fp + 16, blkOff);
  store<u32>(fp + 20, wBlkPos);
  store<u32>(fp + 24, wBlkEntries);

  wBlkIdx++;
  wBlkPos = 0;
  wBlkEntries = 0;
}

export function sstWriterAppend(
  key: u64,
  seq: u64,
  kind: u8,
  valPtr: usize,
  valLen: u16
): bool {
  const actualLen: u16 = kind == KIND_PUT ? valLen : 0;
  const recSize = ENTRY_HDR_SIZE + <u32>actualLen;
  if (wBlkPos + recSize > BLOCK_SIZE) {
    flushCurrentBlock();
    if (<i32>wBlkIdx >= MAX_FENCES || (wBlkIdx + 1) * BLOCK_SIZE > RUN_DATA_CAP) {
      return false;
    }
  }

  const blkOff = wBlkIdx * BLOCK_SIZE;
  const dst = sstDataPtr(wRunId) + <usize>(blkOff + wBlkPos);
  store<u64>(dst + 0, key);
  store<u64>(dst + 8, seq);
  store<u8>(dst + 16, kind);
  store<u16>(dst + 17, actualLen);
  for (let i: u32 = 0; i < <u32>actualLen; i++) {
    store<u8>(dst + ENTRY_HDR_SIZE + i, load<u8>(valPtr + i));
  }

  if (wBlkEntries == 0) {
    wBlkFirstKey = key;
  }
  wBlkLastKey = key;
  wBlkPos += recSize;
  wBlkEntries++;
  wTotalEntries++;
  if (kind != KIND_PUT) wTombstones++;
  return true;
}

export function sstWriterFinish(): void {
  flushCurrentBlock();
  const mp = metaPtr(wRunId);
  store<u32>(mp + 0, wBlkIdx);
  store<u32>(mp + 4, wTotalEntries);
  store<u32>(mp + 8, wBlkIdx * BLOCK_SIZE);
  store<u32>(mp + 12, wTombstones);
}

export function sstFlushMemtable(runId: i32): u32 {
  sstWriterBegin(runId);
  let cur = memFirstNode();
  let lastKey: u64 = 0;
  let hasLast = false;

  while (cur != -1) {
    const k = nodeKey(cur);
    // Keep only newest seq per key on memtable flush
    if (!hasLast || k != lastKey) {
      const s = nodeSeq(cur);
      const kind = nodeKind(cur);
      const voff = nodeValOff(cur);
      const vlen = nodeValLen(cur);
      sstWriterAppend(k, s, kind, memValuePtr(voff), vlen);
      lastKey = k;
      hasLast = true;
    }
    cur = memNextNode(cur);
  }
  sstWriterFinish();
  return sstTotalEntries(runId);
}

export function findFenceBlock(runId: i32, key: u64): i32 {
  const n = sstNumBlocks(runId);
  if (n == 0) return -1;
  let lo: u32 = 0;
  let hi: u32 = n;
  // Find first block where lastKey >= key
  while (lo < hi) {
    const mid = lo + ((hi - lo) >> 1);
    if (fenceLastKey(runId, mid) < key) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  if (lo >= n) return -1;
  if (fenceFirstKey(runId, lo) > key) return -1;
  return <i32>lo;
}

// Point lookup result unpacked in globals to avoid allocations
export let qFound: bool = false;
export let qKind: u8 = 0;
export let qSeq: u64 = 0;
export let qValPtr: usize = 0;
export let qValLen: u16 = 0;

export function sstPointGet(runId: i32, key: u64): bool {
  qFound = false;
  const blk = findFenceBlock(runId, key);
  if (blk < 0) return false;

  const base = sstDataPtr(runId) + <usize>fenceBlockOffset(runId, <u32>blk);
  const used = fenceBlockLen(runId, <u32>blk);
  let pos: u32 = 0;
  while (pos < used) {
    const ep = base + <usize>pos;
    const ek = load<u64>(ep + 0);
    const eseq = load<u64>(ep + 8);
    const ekind = load<u8>(ep + 16);
    const evlen = load<u16>(ep + 17);
    if (ek == key) {
      qFound = true;
      qKind = ekind;
      qSeq = eseq;
      qValPtr = ep + ENTRY_HDR_SIZE;
      qValLen = evlen;
      return true;
    }
    if (ek > key) break;
    pos += ENTRY_HDR_SIZE + <u32>evlen;
  }
  return false;
}

export function sstRangeScanHash(runId: i32, loKey: u64, hiKey: u64, h0: u64): u64 {
  const n = sstNumBlocks(runId);
  if (n == 0) return h0;

  // Binary search first block with lastKey >= loKey
  let lo: u32 = 0;
  let hi: u32 = n;
  while (lo < hi) {
    const mid = lo + ((hi - lo) >> 1);
    if (fenceLastKey(runId, mid) < loKey) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }

  let h = h0;
  for (let b = lo; b < n; b++) {
    if (fenceFirstKey(runId, b) > hiKey) break;
    const base = sstDataPtr(runId) + <usize>fenceBlockOffset(runId, b);
    const used = fenceBlockLen(runId, b);
    let pos: u32 = 0;
    while (pos < used) {
      const ep = base + <usize>pos;
      const ek = load<u64>(ep + 0);
      const eseq = load<u64>(ep + 8);
      const ekind = load<u8>(ep + 16);
      const evlen = load<u16>(ep + 17);
      if (ek >= loKey && ek <= hiKey) {
        h = (h ^ ek) * 1099511628211;
        h = (h ^ eseq) * 1099511628211;
        h = (h ^ <u64>ekind) * 1099511628211;
        for (let i: u32 = 0; i < <u32>evlen; i++) {
          h = (h ^ <u64>load<u8>(ep + ENTRY_HDR_SIZE + i)) * 1099511628211;
        }
      }
      if (ek > hiKey) return h;
      pos += ENTRY_HDR_SIZE + <u32>evlen;
    }
  }
  return h;
}
