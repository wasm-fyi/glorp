import {
  KIND_PUT,
  KIND_TOMBSTONE,
  memGet,
  memInsert,
  memReset,
  nodeKind,
  nodeValLen,
  nodeValOff,
  memValuePtr
} from "./skiplist";
import {
  fenceFirstKey,
  fenceLastKey,
  qFound,
  qKind,
  qSeq,
  qValLen,
  qValPtr,
  sstDataPtr,
  sstFlushMemtable,
  sstNumBlocks,
  sstPointGet,
  sstRangeScanHash,
  sstTombstones,
  sstTotalBytes,
  sstTotalEntries
} from "./sstable";
import {
  compactRuns,
  lastDroppedOlderVersions,
  lastDroppedTombstones
} from "./compaction";

const KEY_SPACE: i32 = 1600;
const tmpVal = memory.data(64);
// Reference ground truth per key in [0..KEY_SPACE): expected seq (u64) & kind (u8) & hash32 (u32)
const refSeq = memory.data(KEY_SPACE * 8);
const refKind = memory.data(KEY_SPACE);
const refTag = memory.data(KEY_SPACE * 4);

@inline
function fnv64U64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

function xorshift32(s: u32): u32 {
  s ^= s << 13;
  s ^= s >> 17;
  s ^= s << 5;
  return s;
}

function resetGroundTruth(): void {
  for (let i: i32 = 0; i < KEY_SPACE; i++) {
    store<u64>(refSeq + <usize>i * 8, 0);
    store<u8>(refKind + <usize>i, 255); // absent
    store<u32>(refTag + <usize>i * 4, 0);
  }
}

function buildValueBytes(key: u64, seq: u64, tag: u32): u16 {
  const len: u16 = <u16>(16 + <u32>((tag >> 4) & 31));
  let v = (<u64>tag << 32) ^ (key * 0x9E3779B97F4A7C15) ^ seq;
  for (let i: u16 = 0; i < len; i++) {
    v = (v ^ <u64>i) * 1099511628211;
    store<u8>(tmpVal + <usize>i, <u8>((v >> 24) & 0xFF));
  }
  return len;
}

function populateMemtableRun(runId: i32, seqBase: u64, seed: u32): u64 {
  memReset();
  let rng = seed;
  let seq = seqBase;

  for (let op: i32 = 0; op < 600; op++) {
    rng = xorshift32(rng);
    // Clustered key selection with overlap across runs
    const kIdx: i32 = <i32>((rng >> 2) % <u32>KEY_SPACE);
    const key: u64 = 10000 + <u64>kIdx;
    seq++;

    const isDel = (rng % 7) == 0 && load<u64>(refSeq + <usize>kIdx * 8) > 0;
    if (isDel) {
      memInsert(key, seq, KIND_TOMBSTONE, 0, 0);
      store<u64>(refSeq + <usize>kIdx * 8, seq);
      store<u8>(refKind + <usize>kIdx, KIND_TOMBSTONE);
      store<u32>(refTag + <usize>kIdx * 4, 0);
    } else {
      const tag = rng ^ (<u32>runId << 24) ^ <u32>op;
      const vlen = buildValueBytes(key, seq, tag);
      memInsert(key, seq, KIND_PUT, tmpVal, vlen);
      store<u64>(refSeq + <usize>kIdx * 8, seq);
      store<u8>(refKind + <usize>kIdx, KIND_PUT);
      store<u32>(refTag + <usize>kIdx * 4, tag);
    }
  }
  return seq;
}

function hashValPtr(ptr: usize, len: u16): u32 {
  let h: u32 = 2166136261;
  for (let i: u16 = 0; i < len; i++) {
    h ^= <u32>load<u8>(ptr + <usize>i);
    h *= 16777619;
  }
  return h;
}

export function benchmark(): u64 {
  resetGroundTruth();
  let h: u64 = 14695981039346656037;
  let seq: u64 = 100;

  // Flush 4 overlapping skiplist memtables into L0 SSTable runs 0..3
  for (let run: i32 = 0; run < 4; run++) {
    seq = populateMemtableRun(run, seq, 0x13572468 + <u32>run * 0x9E3779B9);

    // Spot-check memtable point lookup before flush
    const probeKey: u64 = 10000 + <u64>((run * 137) % KEY_SPACE);
    const mIdx = memGet(probeKey);
    if (mIdx >= 0) {
      h = fnv64U64(h, <u64>nodeKind(mIdx));
      if (nodeKind(mIdx) == KIND_PUT) {
        h = fnv64U64(h, <u64>hashValPtr(memValuePtr(nodeValOff(mIdx)), nodeValLen(mIdx)));
      }
    }

    const entries = sstFlushMemtable(run);
    h = fnv64U64(h, <u64>entries);
    h = fnv64U64(h, <u64>sstNumBlocks(run));
    h = fnv64U64(h, <u64>sstTombstones(run));
  }

  // Verify L0 stack point lookups against ground truth (newest run 3 down to 0)
  for (let kIdx: i32 = 0; kIdx < KEY_SPACE; kIdx += 3) {
    const key: u64 = 10000 + <u64>kIdx;
    const expKind = load<u8>(refKind + <usize>kIdx);
    const expSeq = load<u64>(refSeq + <usize>kIdx * 8);

    let foundInL0 = false;
    let gotKind: u8 = 255;
    let gotSeq: u64 = 0;
    for (let r: i32 = 3; r >= 0; r--) {
      if (sstPointGet(r, key) && qFound) {
        foundInL0 = true;
        gotKind = qKind;
        gotSeq = qSeq;
        break;
      }
    }
    if (expKind == 255) {
      if (foundInL0) return 0xDEAD0001 + <u64>kIdx;
    } else {
      if (!foundInL0 || gotKind != expKind || gotSeq != expSeq) {
        return 0xDEAD0002 + <u64>kIdx;
      }
    }
  }

  // Pass 1: Non-bottommost merge-flush (dropTombstones = false) to verify tombstone preservation
  const keptWithTombs = compactRuns(4, 4, false);
  h = fnv64U64(h, <u64>keptWithTombs);
  h = fnv64U64(h, <u64>lastDroppedOlderVersions);
  h = fnv64U64(h, <u64>sstTombstones(4));

  // Pass 2: Bottommost merge-flush into L1 (dropTombstones = true)
  const keptLive = compactRuns(4, 4, true);
  h = fnv64U64(h, <u64>keptLive);
  h = fnv64U64(h, <u64>lastDroppedOlderVersions);
  h = fnv64U64(h, <u64>lastDroppedTombstones);
  h = fnv64U64(h, <u64>sstNumBlocks(4));

  // Verify every key in KEY_SPACE against compacted L1 SSTable (no tombstones remain)
  for (let kIdx: i32 = 0; kIdx < KEY_SPACE; kIdx++) {
    const key: u64 = 10000 + <u64>kIdx;
    const expKind = load<u8>(refKind + <usize>kIdx);
    const expSeq = load<u64>(refSeq + <usize>kIdx * 8);
    const hit = sstPointGet(4, key) && qFound;

    if (expKind == KIND_PUT) {
      if (!hit || qKind != KIND_PUT || qSeq != expSeq) {
        return 0xDEAD0003 + <u64>kIdx;
      }
      const tag = load<u32>(refTag + <usize>kIdx * 4);
      const expLen = buildValueBytes(key, expSeq, tag);
      if (qValLen != expLen) return 0xDEAD0004 + <u64>kIdx;
      for (let i: u16 = 0; i < expLen; i++) {
        if (load<u8>(qValPtr + <usize>i) != load<u8>(tmpVal + <usize>i)) {
          return 0xDEAD0005 + <u64>kIdx;
        }
      }
    } else {
      if (hit) return 0xDEAD0006 + <u64>kIdx;
    }
  }

  // Range scans over L1 via fence pointers
  h = sstRangeScanHash(4, 10200, 10750, h);
  h = sstRangeScanHash(4, 11100, 11499, h);

  // Hash L1 fence pointers & raw SSTable bytes
  const l1Blks = sstNumBlocks(4);
  for (let b: u32 = 0; b < l1Blks; b++) {
    h = fnv64U64(h, fenceFirstKey(4, b));
    h = fnv64U64(h, fenceLastKey(4, b));
  }
  const l1Bytes = sstTotalBytes(4);
  const l1Ptr = sstDataPtr(4);
  for (let i: u32 = 0; i < l1Bytes; i += 16) {
    h = fnv64U64(h, load<u64>(l1Ptr + <usize>i));
  }

  return h;
}
