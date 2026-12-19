import {
  BLOB_HDR_BYTES,
  KEY_STRIDE,
  MAX_SST_ENTRIES,
  MAX_SST_FILES,
  MEMTABLE_PTR,
  SST_ENTRIES_PTR,
  SST_ENTRY_BYTES,
  SST_FILE_ACTIVE_PTR,
  SST_FILE_COUNT_PTR,
  SST_FILE_LEVEL_PTR,
  SST_FILE_MAX_SEQ_PTR,
  SST_FILE_MIN_SEQ_PTR,
  SST_FILE_START_PTR,
  SST_SCRATCH_PTR,
  WORK_BUF_PTR,
  allocSeqno,
  gMemtableCount,
  gNumSstFiles,
  gSstEntryTop,
  incCompactions,
  setMemtableCount,
  setNumSstFiles,
  setSstEntryTop,
} from "./arena";
import { blobAppend, blobMarkGarbage } from "./blob_slab";
import { compareKey16, copyKey16 } from "./simd_ops";

export const VAL_INLINE: u32 = 0;
export const VAL_BLOB_REF: u32 = 1;
export const VAL_TOMBSTONE: u32 = 2;

export const BLOB_MIN_THRESHOLD: u32 = 256;

@inline
export function entrySetKey(base: usize, keyPtr: usize): void {
  copyKey16(base, keyPtr);
}
@inline
export function entryGetSeq(base: usize): u64 { return load<u64>(base + 16); }
@inline
export function entrySetSeq(base: usize, s: u64): void { store<u64>(base + 16, s); }
@inline
export function entryGetType(base: usize): u32 { return load<u32>(base + 24); }
@inline
export function entrySetType(base: usize, t: u32): void { store<u32>(base + 24, t); }
@inline
export function entryGetFileId(base: usize): u32 { return load<u32>(base + 28); }
@inline
export function entrySetFileId(base: usize, f: u32): void { store<u32>(base + 28, f); }
@inline
export function entryGetBlobOff(base: usize): u32 { return load<u32>(base + 32); }
@inline
export function entrySetBlobOff(base: usize, o: u32): void { store<u32>(base + 32, o); }
@inline
export function entryGetRecBytes(base: usize): u32 { return load<u32>(base + 36); }
@inline
export function entrySetRecBytes(base: usize, b: u32): void { store<u32>(base + 36, b); }

function swapEntries(aPtr: usize, bPtr: usize): void {
  // 40 bytes = 5 x u64
  for (let i: usize = 0; i < 40; i += 8) {
    const tmp = load<u64>(aPtr + i);
    store<u64>(aPtr + i, load<u64>(bPtr + i));
    store<u64>(bPtr + i, tmp);
  }
}

function compareEntries(aPtr: usize, bPtr: usize): i32 {
  const c = compareKey16(aPtr, bPtr);
  if (c != 0) return c;
  // Newer seqno sorts BEFORE older seqno for same key
  const sa = entryGetSeq(aPtr);
  const sb = entryGetSeq(bPtr);
  if (sa > sb) return -1;
  if (sa < sb) return 1;
  return 0;
}

function sortEntries(basePtr: usize, count: i32): void {
  // Iterative insertion/shell sort (fast for <= 1024 memtable entries)
  let gap = count >> 1;
  while (gap > 0) {
    for (let i = gap; i < count; i++) {
      let j = i;
      while (j >= gap) {
        const pCur = basePtr + <usize>(j * SST_ENTRY_BYTES);
        const pPrev = basePtr + <usize>((j - gap) * SST_ENTRY_BYTES);
        if (compareEntries(pCur, pPrev) < 0) {
          swapEntries(pCur, pPrev);
          j -= gap;
        } else {
          break;
        }
      }
    }
    gap >>= 1;
  }
}

function fillSyntheticPayload(dstPtr: usize, len: u32, keyPtr: usize, seqno: u64): void {
  let s = load<u64>(keyPtr) ^ seqno * 0x9E3779B97F4A7C15;
  let off: u32 = 0;
  while (off + 8 <= len) {
    s = (s ^ (s >> 30)) * 0xBF58476D1CE4E5B9;
    store<u64>(dstPtr + <usize>off, s);
    off += 8;
  }
  while (off < len) {
    store<u8>(dstPtr + <usize>off, <u8>(s & 0xFF));
    s >>= 8;
    off++;
  }
}

export function dbPut(keyPtr: usize, payloadLen: u32): void {
  if (gMemtableCount >= 1024) {
    sstFlushMemtable();
  }
  const seq = allocSeqno();
  const idx = gMemtableCount;
  setMemtableCount(idx + 1);
  const dst = MEMTABLE_PTR + <usize>(idx * SST_ENTRY_BYTES);
  entrySetKey(dst, keyPtr);
  entrySetSeq(dst, seq);

  if (payloadLen >= BLOB_MIN_THRESHOLD) {
    fillSyntheticPayload(WORK_BUF_PTR, payloadLen, keyPtr, seq);
    const packed = blobAppend(keyPtr, seq, WORK_BUF_PTR, payloadLen, 1);
    const fileId = <u32>(packed >> 32);
    const slabOff = <u32>(packed & 0xFFFFFFFF);
    entrySetType(dst, VAL_BLOB_REF);
    entrySetFileId(dst, fileId);
    entrySetBlobOff(dst, slabOff);
    entrySetRecBytes(dst, <u32>BLOB_HDR_BYTES + payloadLen);
  } else {
    entrySetType(dst, VAL_INLINE);
    entrySetFileId(dst, <u32>(seq & 0xFFFFFFFF));
    entrySetBlobOff(dst, payloadLen);
    entrySetRecBytes(dst, payloadLen);
  }
}

export function dbDelete(keyPtr: usize): void {
  if (gMemtableCount >= 1024) {
    sstFlushMemtable();
  }
  const seq = allocSeqno();
  const idx = gMemtableCount;
  setMemtableCount(idx + 1);
  const dst = MEMTABLE_PTR + <usize>(idx * SST_ENTRY_BYTES);
  entrySetKey(dst, keyPtr);
  entrySetSeq(dst, seq);
  entrySetType(dst, VAL_TOMBSTONE);
  entrySetFileId(dst, 0);
  entrySetBlobOff(dst, 0);
  entrySetRecBytes(dst, 0);
}

function allocSstSlot(): i32 {
  for (let i: i32 = 0; i < gNumSstFiles; i++) {
    if (load<u32>(SST_FILE_ACTIVE_PTR + <usize>(i << 2)) == 0) {
      return i;
    }
  }
  if (gNumSstFiles >= MAX_SST_FILES) unreachable();
  const id = gNumSstFiles;
  setNumSstFiles(id + 1);
  return id;
}

/**
 * Flushes memtable to an L0 SSTable, deduplicating multiple updates to the
 * same key within the memtable and immediately marking superseded blobs as garbage.
 */
export function sstFlushMemtable(): void {
  if (gMemtableCount == 0) return;

  sortEntries(MEMTABLE_PTR, gMemtableCount);

  if (gSstEntryTop + gMemtableCount > MAX_SST_ENTRIES) {
    sstCompactAllToLevel(2);
  }

  const startIdx = gSstEntryTop;
  let outCount: i32 = 0;
  let minSeq: u64 = 0xFFFFFFFFFFFFFFFF;
  let maxSeq: u64 = 0;

  let i: i32 = 0;
  while (i < gMemtableCount) {
    const src = MEMTABLE_PTR + <usize>(i * SST_ENTRY_BYTES);
    const dst = SST_ENTRIES_PTR + <usize>((startIdx + outCount) * SST_ENTRY_BYTES);
    memory.copy(dst, src, <usize>SST_ENTRY_BYTES);
    const seq = entryGetSeq(src);
    if (seq < minSeq) minSeq = seq;
    if (seq > maxSeq) maxSeq = seq;
    outCount++;

    // Skip older versions of same key inside this memtable
    i++;
    while (i < gMemtableCount) {
      const dup = MEMTABLE_PTR + <usize>(i * SST_ENTRY_BYTES);
      if (compareKey16(src, dup) == 0) {
        if (entryGetType(dup) == VAL_BLOB_REF) {
          blobMarkGarbage(entryGetFileId(dup), entryGetRecBytes(dup));
        }
        i++;
      } else {
        break;
      }
    }
  }

  setSstEntryTop(startIdx + outCount);
  setMemtableCount(0);

  const fid = allocSstSlot();
  store<u32>(SST_FILE_LEVEL_PTR + <usize>(fid << 2), 0);
  store<u32>(SST_FILE_START_PTR + <usize>(fid << 2), <u32>startIdx);
  store<u32>(SST_FILE_COUNT_PTR + <usize>(fid << 2), <u32>outCount);
  store<u32>(SST_FILE_ACTIVE_PTR + <usize>(fid << 2), 1);
  store<u64>(SST_FILE_MIN_SEQ_PTR + <usize>(fid << 3), minSeq);
  store<u64>(SST_FILE_MAX_SEQ_PTR + <usize>(fid << 3), maxSeq);

  // Trigger compaction automatically when L0 accumulates >= 4 files
  let l0Count: i32 = 0;
  for (let s: i32 = 0; s < gNumSstFiles; s++) {
    if (
      load<u32>(SST_FILE_ACTIVE_PTR + <usize>(s << 2)) != 0 &&
      load<u32>(SST_FILE_LEVEL_PTR + <usize>(s << 2)) == 0
    ) {
      l0Count++;
    }
  }
  if (l0Count >= 4) {
    sstCompactAllToLevel(1);
  }
}

/**
 * Multi-way SST compaction merging all active SSTables into a single sorted
 * run at `targetLevel`, dropping overwritten versions & tombstones and updating
 * BlobFile live-byte ratios.
 */
export function sstCompactAllToLevel(targetLevel: u32): void {
  // Gather all active SST entries into SST_SCRATCH_PTR
  let totalIn: i32 = 0;
  for (let s: i32 = 0; s < gNumSstFiles; s++) {
    if (load<u32>(SST_FILE_ACTIVE_PTR + <usize>(s << 2)) != 0) {
      const st = <i32>load<u32>(SST_FILE_START_PTR + <usize>(s << 2));
      const cnt = <i32>load<u32>(SST_FILE_COUNT_PTR + <usize>(s << 2));
      memory.copy(
        SST_SCRATCH_PTR + <usize>(totalIn * SST_ENTRY_BYTES),
        SST_ENTRIES_PTR + <usize>(st * SST_ENTRY_BYTES),
        <usize>(cnt * SST_ENTRY_BYTES)
      );
      totalIn += cnt;
      store<u32>(SST_FILE_ACTIVE_PTR + <usize>(s << 2), 0);
    }
  }

  if (totalIn == 0) {
    setSstEntryTop(0);
    return;
  }

  sortEntries(SST_SCRATCH_PTR, totalIn);

  let outCount: i32 = 0;
  let minSeq: u64 = 0xFFFFFFFFFFFFFFFF;
  let maxSeq: u64 = 0;
  const dropTombstones = targetLevel >= 2;

  let i: i32 = 0;
  while (i < totalIn) {
    const cur = SST_SCRATCH_PTR + <usize>(i * SST_ENTRY_BYTES);
    const typ = entryGetType(cur);

    // Keep newest version unless it's a tombstone at bottommost level
    if (!(dropTombstones && typ == VAL_TOMBSTONE)) {
      const dst = SST_ENTRIES_PTR + <usize>(outCount * SST_ENTRY_BYTES);
      memory.copy(dst, cur, <usize>SST_ENTRY_BYTES);
      const seq = entryGetSeq(cur);
      if (seq < minSeq) minSeq = seq;
      if (seq > maxSeq) maxSeq = seq;
      outCount++;
    }

    // Any older versions of this key are obsolete -> mark their blobs as garbage!
    i++;
    while (i < totalIn) {
      const older = SST_SCRATCH_PTR + <usize>(i * SST_ENTRY_BYTES);
      if (compareKey16(cur, older) == 0) {
        if (entryGetType(older) == VAL_BLOB_REF) {
          blobMarkGarbage(entryGetFileId(older), entryGetRecBytes(older));
        }
        i++;
      } else {
        break;
      }
    }
  }

  setSstEntryTop(outCount);

  if (outCount > 0) {
    const fid = allocSstSlot();
    store<u32>(SST_FILE_LEVEL_PTR + <usize>(fid << 2), targetLevel);
    store<u32>(SST_FILE_START_PTR + <usize>(fid << 2), 0);
    store<u32>(SST_FILE_COUNT_PTR + <usize>(fid << 2), <u32>outCount);
    store<u32>(SST_FILE_ACTIVE_PTR + <usize>(fid << 2), 1);
    store<u64>(SST_FILE_MIN_SEQ_PTR + <usize>(fid << 3), minSeq);
    store<u64>(SST_FILE_MAX_SEQ_PTR + <usize>(fid << 3), maxSeq);
  }
  incCompactions();
}

/**
 * Tail-recursive binary search across a sorted SSTable run (Wasm 3.0 return_call eligible).
 */
export function sstBinarySearch(
  basePtr: usize,
  lo: i32,
  hi: i32,
  keyPtr: usize
): i32 {
  if (lo > hi) return -1;
  const mid = lo + ((hi - lo) >> 1);
  const midPtr = basePtr + <usize>(mid * SST_ENTRY_BYTES);
  const cmp = compareKey16(midPtr, keyPtr);
  if (cmp == 0) {
    // Walk left to find the highest-seqno entry if duplicates existed
    let idx = mid;
    while (idx > lo) {
      const prevPtr = basePtr + <usize>((idx - 1) * SST_ENTRY_BYTES);
      if (compareKey16(prevPtr, keyPtr) == 0) idx--;
      else break;
    }
    return idx;
  }
  if (cmp < 0) return sstBinarySearch(basePtr, mid + 1, hi, keyPtr);
  return sstBinarySearch(basePtr, lo, mid - 1, keyPtr);
}

/**
 * Point lookup across all active SSTables (newest level/file first).
 * Returns pointer to winning SST entry or 0 if not found.
 */
export function sstLookupEntry(keyPtr: usize): usize {
  let bestPtr: usize = 0;
  let bestSeq: u64 = 0;

  for (let s: i32 = 0; s < gNumSstFiles; s++) {
    if (load<u32>(SST_FILE_ACTIVE_PTR + <usize>(s << 2)) == 0) continue;
    const st = <i32>load<u32>(SST_FILE_START_PTR + <usize>(s << 2));
    const cnt = <i32>load<u32>(SST_FILE_COUNT_PTR + <usize>(s << 2));
    if (cnt == 0) continue;

    const runPtr = SST_ENTRIES_PTR + <usize>(st * SST_ENTRY_BYTES);
    const hit = sstBinarySearch(runPtr, 0, cnt - 1, keyPtr);
    if (hit >= 0) {
      const p = runPtr + <usize>(hit * SST_ENTRY_BYTES);
      const seq = entryGetSeq(p);
      if (seq > bestSeq) {
        bestSeq = seq;
        bestPtr = p;
      }
    }
  }
  return bestPtr;
}
