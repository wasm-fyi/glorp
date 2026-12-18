import { KIND_PUT } from "./skiplist";
import {
  ENTRY_HDR_SIZE,
  fenceBlockLen,
  fenceBlockOffset,
  sstDataPtr,
  sstNumBlocks,
  sstWriterAppend,
  sstWriterBegin,
  sstWriterFinish
} from "./sstable";

const MAX_MERGE_RUNS: i32 = 4;

// Per-run cursor layout (32 bytes):
// 0..4   : blkIdx (u32)
// 4..8   : posInBlk (u32)
// 8..16  : key (u64)
// 16..24 : seq (u64)
// 24     : kind (u8)
// 25     : valid (u8)
// 26..28 : valLen (u16)
// 28..32 : valOffAbs (u32 offset within sstDataPtr(runId))
const CUR_STRIDE: i32 = 32;
const cursors = memory.data(MAX_MERGE_RUNS * CUR_STRIDE);

@inline
function curPtr(r: i32): usize {
  return cursors + <usize>r * CUR_STRIDE;
}

function loadCursorEntry(r: i32, runId: i32, blkIdx: u32, posInBlk: u32): void {
  const cp = curPtr(r);
  const numBlks = sstNumBlocks(runId);
  let b = blkIdx;
  let p = posInBlk;

  while (b < numBlks) {
    const used = fenceBlockLen(runId, b);
    if (p < used) {
      const blkOff = fenceBlockOffset(runId, b);
      const ep = sstDataPtr(runId) + <usize>(blkOff + p);
      store<u32>(cp + 0, b);
      store<u32>(cp + 4, p);
      store<u64>(cp + 8, load<u64>(ep + 0));
      store<u64>(cp + 16, load<u64>(ep + 8));
      store<u8>(cp + 24, load<u8>(ep + 16));
      store<u8>(cp + 25, 1);
      store<u16>(cp + 26, load<u16>(ep + 17));
      store<u32>(cp + 28, blkOff + p + ENTRY_HDR_SIZE);
      return;
    }
    b++;
    p = 0;
  }
  store<u8>(cp + 25, 0);
}

function advanceCursor(r: i32, runId: i32): void {
  const cp = curPtr(r);
  const b = load<u32>(cp + 0);
  const p = load<u32>(cp + 4);
  const vlen = load<u16>(cp + 26);
  loadCursorEntry(r, runId, b, p + ENTRY_HDR_SIZE + <u32>vlen);
}

export let lastDroppedOlderVersions: u32 = 0;
export let lastDroppedTombstones: u32 = 0;

export function compactRuns(
  numSrcRuns: i32,
  dstRunId: i32,
  dropTombstones: bool
): u32 {
  for (let r: i32 = 0; r < numSrcRuns; r++) {
    loadCursorEntry(r, r, 0, 0);
  }

  sstWriterBegin(dstRunId);
  lastDroppedOlderVersions = 0;
  lastDroppedTombstones = 0;

  let hasLastKey = false;
  let lastKey: u64 = 0;
  let written: u32 = 0;

  while (true) {
    let bestRun: i32 = -1;
    let bestKey: u64 = 0;
    let bestSeq: u64 = 0;

    for (let r: i32 = 0; r < numSrcRuns; r++) {
      const cp = curPtr(r);
      if (load<u8>(cp + 25) == 0) continue;
      const k = load<u64>(cp + 8);
      const s = load<u64>(cp + 16);
      if (bestRun < 0 || k < bestKey || (k == bestKey && s > bestSeq)) {
        bestRun = r;
        bestKey = k;
        bestSeq = s;
      }
    }

    if (bestRun < 0) break;

    const cp = curPtr(bestRun);
    const kind = load<u8>(cp + 24);
    const vlen = load<u16>(cp + 26);
    const voff = load<u32>(cp + 28);
    const vptr = sstDataPtr(bestRun) + <usize>voff;

    if (hasLastKey && bestKey == lastKey) {
      // Older version shadowed by higher-seq entry
      lastDroppedOlderVersions++;
    } else {
      hasLastKey = true;
      lastKey = bestKey;
      if (kind != KIND_PUT && dropTombstones) {
        lastDroppedTombstones++;
      } else {
        sstWriterAppend(bestKey, bestSeq, kind, vptr, vlen);
        written++;
      }
    }

    advanceCursor(bestRun, bestRun);
  }

  sstWriterFinish();
  return written;
}
