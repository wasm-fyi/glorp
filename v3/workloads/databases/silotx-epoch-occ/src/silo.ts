import {
  EPOCH_MASK,
  EPOCH_SHIFT,
  LOCK_BIT,
  MAX_READ_SET,
  MAX_RETIRE_SLOTS,
  MAX_WRITE_SET,
  NUM_RECORDS,
  NUM_WORKERS,
  READ_COUNT_PTR,
  READ_SET_PTR,
  RECORD_BYTES,
  RETIRE_LOG_PTR,
  SIMD_CUR_HI_PTR,
  SIMD_CUR_LO_PTR,
  SIMD_OBS_HI_PTR,
  SIMD_OBS_LO_PTR,
  TABLE_PTR,
  TID_SEQ_STEP,
  WORKER_ACTIVE_PTR,
  WORKER_EPOCH_PTR,
  WORKER_LAST_TID_PTR,
  WORKER_LOCK_OWNER_PTR,
  WRITE_COUNT_PTR,
  WRITE_SET_PTR,
  addReclaimed,
  gGlobalEpoch,
  gRetireHead,
  gRetireTail,
  incAbortsLock,
  incAbortsReadVal,
  incCommits,
  setGlobalEpoch,
  setRetireHead,
  setRetireTail,
  setSafeEpoch,
} from "./arena";
import { simdPayloadDigest, simdValidateTidBatch4 } from "./simd_occ";

@inline
export function recPtr(recIdx: i32): usize {
  return TABLE_PTR + <usize>(recIdx * RECORD_BYTES);
}

@inline
export function recGetTid(recIdx: i32): u64 {
  return load<u64>(recPtr(recIdx));
}

@inline
export function recGetBalance(recIdx: i32): i64 {
  return load<i64>(recPtr(recIdx) + 8);
}

@inline
function readEntryPtr(wid: i32, idx: i32): usize {
  return READ_SET_PTR + <usize>((wid * MAX_READ_SET + idx) * 16);
}

@inline
function writeEntryPtr(wid: i32, idx: i32): usize {
  return WRITE_SET_PTR + <usize>((wid * MAX_WRITE_SET + idx) * 32);
}

export function initRecords(initialBalance: i64): void {
  const initTid: u64 = (1 << EPOCH_SHIFT) | TID_SEQ_STEP;
  for (let i: i32 = 0; i < NUM_RECORDS; i++) {
    const p = recPtr(i);
    store<u64>(p + 0, initTid);
    store<i64>(p + 8, initialBalance);
    store<u64>(p + 16, (<u64>i * 0x9E3779B97F4A7C15) ^ 0x12345678);
    store<u64>(p + 24, (<u64>i * 0xBF58476D1CE4E5B9) ^ 0x9ABCDEF0);
  }
}

export function txBegin(wid: i32): void {
  store<u32>(READ_COUNT_PTR + <usize>(wid << 2), 0);
  store<u32>(WRITE_COUNT_PTR + <usize>(wid << 2), 0);
  store<u32>(WORKER_ACTIVE_PTR + <usize>(wid << 2), 1);
  store<u64>(WORKER_EPOCH_PTR + <usize>(wid << 3), gGlobalEpoch);
}

/**
 * Reads a record under Silo OCC snapshot semantics:
 *   - If already buffered in worker's WriteSet, returns buffered balance.
 *   - Otherwise reads record TID (retrying/bailing if locked), snapshots TID into
 *     ReadSet, and returns observed balance.
 * Returns false if record was locked by another worker (transaction should abort).
 */
export function txRead(wid: i32, recIdx: i32, outBalPtr: usize): bool {
  // Check local WriteSet first (read-your-own-writes)
  const wcnt = <i32>load<u32>(WRITE_COUNT_PTR + <usize>(wid << 2));
  for (let i: i32 = 0; i < wcnt; i++) {
    const wp = writeEntryPtr(wid, i);
    if (<i32>load<u32>(wp) == recIdx) {
      store<i64>(outBalPtr, load<i64>(wp + 8));
      return true;
    }
  }

  const p = recPtr(recIdx);
  const tid = load<u64>(p);
  if ((tid & LOCK_BIT) != 0) {
    // Locked by concurrent writer -> optimistic abort
    return false;
  }

  const bal = load<i64>(p + 8);
  const tidAfter = load<u64>(p);
  if (tid != tidAfter) return false;

  const rcnt = <i32>load<u32>(READ_COUNT_PTR + <usize>(wid << 2));
  if (rcnt < MAX_READ_SET) {
    const rp = readEntryPtr(wid, rcnt);
    store<u32>(rp + 0, <u32>recIdx);
    store<u32>(rp + 4, 0);
    store<u64>(rp + 8, tid);
    store<u32>(READ_COUNT_PTR + <usize>(wid << 2), <u32>(rcnt + 1));
  }
  store<i64>(outBalPtr, bal);
  return true;
}

export function txWrite(
  wid: i32,
  recIdx: i32,
  newBalance: i64,
  pLo: u64,
  pHi: u64
): void {
  const wcnt = <i32>load<u32>(WRITE_COUNT_PTR + <usize>(wid << 2));
  for (let i: i32 = 0; i < wcnt; i++) {
    const wp = writeEntryPtr(wid, i);
    if (<i32>load<u32>(wp) == recIdx) {
      store<i64>(wp + 8, newBalance);
      store<u64>(wp + 16, pLo);
      store<u64>(wp + 24, pHi);
      return;
    }
  }
  if (wcnt >= MAX_WRITE_SET) unreachable();
  const wp = writeEntryPtr(wid, wcnt);
  store<u32>(wp + 0, <u32>recIdx);
  store<u32>(wp + 4, 0); // unlocked
  store<i64>(wp + 8, newBalance);
  store<u64>(wp + 16, pLo);
  store<u64>(wp + 24, pHi);
  store<u32>(WRITE_COUNT_PTR + <usize>(wid << 2), <u32>(wcnt + 1));
}

function sortWriteSetByRecIdx(wid: i32, wcnt: i32): void {
  for (let i: i32 = 1; i < wcnt; i++) {
    let j = i;
    while (j > 0) {
      const a = writeEntryPtr(wid, j - 1);
      const b = writeEntryPtr(wid, j);
      if (load<u32>(a) > load<u32>(b)) {
        for (let off: usize = 0; off < 32; off += 8) {
          const t = load<u64>(a + off);
          store<u64>(a + off, load<u64>(b + off));
          store<u64>(b + off, t);
        }
        j--;
      } else {
        break;
      }
    }
  }
}

function unlockWriteSet(wid: i32, wcnt: i32): void {
  for (let i: i32 = 0; i < wcnt; i++) {
    const wp = writeEntryPtr(wid, i);
    if (load<u32>(wp + 4) != 0) {
      const recIdx = <i32>load<u32>(wp);
      const p = recPtr(recIdx);
      store<u64>(p, load<u64>(p) & ~LOCK_BIT);
      store<i32>(WORKER_LOCK_OWNER_PTR + <usize>(recIdx << 2), -1);
      store<u32>(wp + 4, 0);
    }
  }
}

export function txAbort(wid: i32): void {
  const wcnt = <i32>load<u32>(WRITE_COUNT_PTR + <usize>(wid << 2));
  unlockWriteSet(wid, wcnt);
  store<u32>(WORKER_ACTIVE_PTR + <usize>(wid << 2), 0);
}

function isWrittenBySelf(wid: i32, wcnt: i32, recIdx: i32): bool {
  for (let i: i32 = 0; i < wcnt; i++) {
    if (<i32>load<u32>(writeEntryPtr(wid, i)) == recIdx) return true;
  }
  return false;
}

function retireOldVersion(epoch: u64, recIdx: i32, checksum: u32): void {
  const nextTail = (gRetireTail + 1) & (MAX_RETIRE_SLOTS - 1);
  if (nextTail == gRetireHead) {
    // Force advance head if ring full
    const hp = RETIRE_LOG_PTR + <usize>(gRetireHead * 16);
    addReclaimed(1, <u64>load<u32>(hp + 12));
    setRetireHead((gRetireHead + 1) & (MAX_RETIRE_SLOTS - 1));
  }
  const tp = RETIRE_LOG_PTR + <usize>(gRetireTail * 16);
  store<u64>(tp + 0, epoch);
  store<u32>(tp + 8, <u32>recIdx);
  store<u32>(tp + 12, checksum);
  setRetireTail(nextTail);
}

/**
 * Silo 3-Phase Commit Protocol:
 *   Phase 1: Lock WriteSet in sorted key order; abort on lock conflict.
 *   Phase 2: Validate ReadSet TIDs (using Wasm 3.0 relaxed_laneselect SIMD batches);
 *            abort if any read record changed or is locked by another worker.
 *   Phase 3: Compute monotonic commit TID in current epoch, retire old version,
 *            write new values, and release locks.
 */
export function txCommit(wid: i32): bool {
  const wcnt = <i32>load<u32>(WRITE_COUNT_PTR + <usize>(wid << 2));
  const rcnt = <i32>load<u32>(READ_COUNT_PTR + <usize>(wid << 2));

  // Phase 1: Lock WriteSet in sorted key order
  sortWriteSetByRecIdx(wid, wcnt);
  let maxTid: u64 = load<u64>(WORKER_LAST_TID_PTR + <usize>(wid << 3));

  for (let i: i32 = 0; i < wcnt; i++) {
    const wp = writeEntryPtr(wid, i);
    const recIdx = <i32>load<u32>(wp);
    const p = recPtr(recIdx);
    const curTid = load<u64>(p);
    if ((curTid & LOCK_BIT) != 0) {
      unlockWriteSet(wid, i);
      store<u32>(WORKER_ACTIVE_PTR + <usize>(wid << 2), 0);
      incAbortsLock();
      return false;
    }
    store<u64>(p, curTid | LOCK_BIT);
    store<i32>(WORKER_LOCK_OWNER_PTR + <usize>(recIdx << 2), wid);
    store<u32>(wp + 4, 1);
    if (curTid > maxTid) maxTid = curTid;
  }

  // Snapshot global epoch after acquiring write locks
  const commitEpoch = gGlobalEpoch;

  // Phase 2: Validate ReadSet using SIMD batches of 4
  if (rcnt > 0) {
    for (let i: i32 = 0; i < rcnt; i++) {
      const rp = readEntryPtr(wid, i);
      const recIdx = <i32>load<u32>(rp + 0);
      const obsTid = load<u64>(rp + 8);
      let curTid = recGetTid(recIdx);

      // If this record is locked by ourselves, mask out LOCK_BIT for TID comparison
      if ((curTid & LOCK_BIT) != 0 && isWrittenBySelf(wid, wcnt, recIdx)) {
        curTid = curTid & ~LOCK_BIT;
      }

      if (obsTid > maxTid) maxTid = obsTid;
      store<u32>(SIMD_OBS_LO_PTR + <usize>(i << 2), <u32>(obsTid & 0xFFFFFFFF));
      store<u32>(SIMD_OBS_HI_PTR + <usize>(i << 2), <u32>(obsTid >> 32));
      store<u32>(SIMD_CUR_LO_PTR + <usize>(i << 2), <u32>(curTid & 0xFFFFFFFF));
      store<u32>(SIMD_CUR_HI_PTR + <usize>(i << 2), <u32>(curTid >> 32));
    }

    // Pad tail up to multiple of 4 with matching zeros
    const padded = (rcnt + 3) & ~3;
    for (let i = rcnt; i < padded; i++) {
      store<u32>(SIMD_OBS_LO_PTR + <usize>(i << 2), 0);
      store<u32>(SIMD_OBS_HI_PTR + <usize>(i << 2), 0);
      store<u32>(SIMD_CUR_LO_PTR + <usize>(i << 2), 0);
      store<u32>(SIMD_CUR_HI_PTR + <usize>(i << 2), 0);
    }

    for (let b: i32 = 0; b < padded; b += 4) {
      if (!simdValidateTidBatch4(
        SIMD_OBS_LO_PTR,
        SIMD_OBS_HI_PTR,
        SIMD_CUR_LO_PTR,
        SIMD_CUR_HI_PTR,
        <usize>(b << 2)
      )) {
        unlockWriteSet(wid, wcnt);
        store<u32>(WORKER_ACTIVE_PTR + <usize>(wid << 2), 0);
        incAbortsReadVal();
        return false;
      }
    }
  }

  // Phase 3: Compute monotonic commit TID in commitEpoch
  let nextTid = (maxTid & ~LOCK_BIT) + TID_SEQ_STEP;
  const tidEpoch = nextTid >> EPOCH_SHIFT;
  if (tidEpoch < commitEpoch) {
    nextTid = (commitEpoch << EPOCH_SHIFT) | TID_SEQ_STEP;
  } else {
    nextTid = (commitEpoch << EPOCH_SHIFT) | (nextTid & ~EPOCH_MASK);
  }
  store<u64>(WORKER_LAST_TID_PTR + <usize>(wid << 3), nextTid);

  for (let i: i32 = 0; i < wcnt; i++) {
    const wp = writeEntryPtr(wid, i);
    const recIdx = <i32>load<u32>(wp);
    const p = recPtr(recIdx);

    const oldDigest = simdPayloadDigest(p + 16);
    retireOldVersion(commitEpoch, recIdx, oldDigest);

    store<i64>(p + 8, load<i64>(wp + 8));
    store<u64>(p + 16, load<u64>(wp + 16));
    store<u64>(p + 24, load<u64>(wp + 24));
    // Publish new TID with lock bit cleared
    store<u64>(p + 0, nextTid);
    store<i32>(WORKER_LOCK_OWNER_PTR + <usize>(recIdx << 2), -1);
    store<u32>(wp + 4, 0);
  }

  store<u32>(WORKER_ACTIVE_PTR + <usize>(wid << 2), 0);
  incCommits();
  return true;
}

/**
 * Advances global epoch and reclaims retired versions whose epoch < minActiveEpoch - 1.
 */
export function epochAdvanceAndReclaim(): u32 {
  const newGlobal = gGlobalEpoch + 1;
  setGlobalEpoch(newGlobal);

  let minActive = newGlobal;
  for (let w: i32 = 0; w < NUM_WORKERS; w++) {
    if (load<u32>(WORKER_ACTIVE_PTR + <usize>(w << 2)) != 0) {
      const we = load<u64>(WORKER_EPOCH_PTR + <usize>(w << 3));
      if (we < minActive) minActive = we;
    }
  }

  const safe = minActive > 1 ? minActive - 1 : 0;
  setSafeEpoch(safe);

  let reclaimed: u32 = 0;
  let csumXor: u64 = 0;
  let head = gRetireHead;
  while (head != gRetireTail) {
    const hp = RETIRE_LOG_PTR + <usize>(head * 16);
    const rEpoch = load<u64>(hp);
    if (rEpoch >= safe) break;
    csumXor ^= <u64>load<u32>(hp + 12) + (<u64>load<u32>(hp + 8) << 32);
    reclaimed++;
    head = (head + 1) & (MAX_RETIRE_SLOTS - 1);
  }
  setRetireHead(head);
  if (reclaimed > 0) {
    addReclaimed(reclaimed, csumXor);
  }
  return reclaimed;
}
