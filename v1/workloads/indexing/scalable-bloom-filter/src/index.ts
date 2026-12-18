// Scalable Bloom Filter benchmark driver: insertion growth, 0-FN check, and FP rate audit.
// Pure Wasm 1.0 MVP, zero host imports, 100% idempotent.

import {
  numSlices,
  sbfContains,
  sbfInit,
  sbfInsert,
  sliceBitsSet,
  sliceCap,
  sliceCount,
  sliceK,
  sliceMBits,
  totalInserted,
  totalWordsUsed
} from "./sbf";

const KEY_BUF_PTR: usize = memory.data(64);

@inline
function fnv1aU64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

function formatKey(prefix: u32, id: u32): u32 {
  // Deterministic 16-byte structured key: "k:<prefix>:<id>" encoded cleanly
  store<u32>(KEY_BUF_PTR, 0x3A79656B ^ prefix);
  store<u32>(KEY_BUF_PTR + 4, id);
  store<u32>(KEY_BUF_PTR + 8, (id * 2654435761) ^ (prefix * 2246822519));
  store<u32>(KEY_BUF_PTR + 12, (id << 5) ^ (id >> 3) ^ 0xA5A55A5A);
  return 16;
}

export function benchmark(): u64 {
  let hash: u64 = 14695981039346656037;

  for (let pass: i32 = 0; pass < 3; pass++) {
    const n0: u32 = pass == 0 ? 64 : (pass == 1 ? 96 : 128);
    const p0: f64 = pass == 0 ? 0.04 : (pass == 1 ? 0.02 : 0.01);
    const tightNum: u32 = pass == 0 ? 1 : (pass == 1 ? 3 : 4);
    const tightDen: u32 = pass == 0 ? 2 : (pass == 1 ? 4 : 5);
    const insertCount: u32 = 1600 + <u32>pass * 600;

    if (!sbfInit(n0, p0, tightNum, tightDen)) {
      return 0xDEAD0001;
    }

    for (let i: u32 = 0; i < insertCount; i++) {
      const kLen = formatKey(<u32>(pass + 1), i);
      if (!sbfInsert(KEY_BUF_PTR, kLen)) {
        return 0xDEAD0002;
      }
    }

    if (numSlices < 4 || totalInserted == 0) {
      return 0xDEAD0003;
    }

    // Verify monotonically tightening k_i and doubling capacities across slices
    for (let s: i32 = 1; s < numSlices; s++) {
      if (sliceCap(s) != sliceCap(s - 1) * 2) return 0xDEAD0004;
      if (sliceK(s) < sliceK(s - 1)) return 0xDEAD0005;
    }

    // Audit 1: ZERO false negatives across every inserted key
    for (let i: u32 = 0; i < insertCount; i++) {
      const kLen = formatKey(<u32>(pass + 1), i);
      if (!sbfContains(KEY_BUF_PTR, kLen)) {
        return 0xDEAD000600000000 | <u64>i;
      }
    }

    // Audit 2: Measure empirical false positives across 4096 disjoint keys
    let fpCount: u32 = 0;
    const probePrefix: u32 = <u32>(pass + 101);
    for (let j: u32 = 0; j < 4096; j++) {
      const kLen = formatKey(probePrefix, j + 100000);
      if (sbfContains(KEY_BUF_PTR, kLen)) {
        fpCount += 1;
      }
    }
    // Sanity bound: empirical FP should remain bounded well under 10%
    if (fpCount > 410) {
      return 0xDEAD000700000000 | <u64>fpCount;
    }

    hash = fnv1aU64(hash, <u64>numSlices);
    hash = fnv1aU64(hash, <u64>totalWordsUsed);
    hash = fnv1aU64(hash, <u64>totalInserted);
    hash = fnv1aU64(hash, <u64>fpCount);
    for (let s: i32 = 0; s < numSlices; s++) {
      hash = fnv1aU64(hash, <u64>sliceMBits(s));
      hash = fnv1aU64(hash, <u64>sliceCount(s));
      hash = fnv1aU64(hash, <u64>sliceK(s));
      hash = fnv1aU64(hash, <u64>sliceBitsSet(s));
    }
  }

  return hash;
}
