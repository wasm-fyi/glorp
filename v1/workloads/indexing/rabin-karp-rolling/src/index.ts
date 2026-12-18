// Rabin-Karp multi-pattern streaming substring search with dual prime moduli.
// Pure Wasm 1.0 MVP, zero host imports, 100% idempotent.

import {
  numGroups,
  resetRollingGroups,
  resetStreamCursors,
  rollGroupByte
} from "./hash";
import {
  MAX_PATTERNS,
  PAT_ARENA_PTR,
  PAT_MATCH_CNT_PTR,
  addPattern,
  dualModFalseHits,
  exactMatchCount,
  hashHitCount,
  numPatterns,
  probeGroupMatches,
  resetPatternTable
} from "./table";
import {
  SCRATCH_PAT_PTR,
  TEXT_BUF_CAP,
  TEXT_BUF_PTR,
  generatePattern,
  generateTextCorpus,
  seedRng
} from "./corpus";

const PAT_OFF_BUF: usize = memory.data(256 * 4);
const PAT_LEN_BUF: usize = memory.data(256 * 4);

@inline
function fnv1aU64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

// Brute-force exact reference count for pattern `patOff..patOff+patLen` over `textPtr..textPtr+textLen`.
function bruteForceCount(textPtr: usize, textLen: usize, patPtr: usize, patLen: u32): u32 {
  if (<usize>patLen > textLen) return 0;
  let cnt: u32 = 0;
  const limit = textLen - <usize>patLen;
  for (let i: usize = 0; i <= limit; i++) {
    let ok = true;
    for (let j: u32 = 0; j < patLen; j++) {
      if (load<u8>(textPtr + i + <usize>j) != load<u8>(patPtr + <usize>j)) {
        ok = false;
        break;
      }
    }
    if (ok) cnt += 1;
  }
  return cnt;
}

function runStreamingScan(textLen: usize, chunkCyclePtr: usize, chunkCycleLen: i32): u64 {
  resetStreamCursors();
  let digest: u64 = 14695981039346656037;
  let pos: usize = 0;
  let cIdx: i32 = 0;

  while (pos < textLen) {
    let chunkSize = <usize>load<u32>(chunkCyclePtr + <usize>cIdx * 4);
    cIdx += 1;
    if (cIdx >= chunkCycleLen) cIdx = 0;
    if (pos + chunkSize > textLen) chunkSize = textLen - pos;

    for (let k: usize = 0; k < chunkSize; k++) {
      const b = load<u8>(TEXT_BUF_PTR + pos + k);
      const streamOffset = <u32>(pos + k);
      for (let g: i32 = 0; g < numGroups; g++) {
        const packed = rollGroupByte(g, b);
        if (packed != 0) {
          digest = probeGroupMatches(g, packed, streamOffset, digest);
        }
      }
    }
    pos += chunkSize;
  }
  return digest;
}

const CHUNK_SIZES_PTR: usize = memory.data(4 * 4);

export function benchmark(): u64 {
  let hash: u64 = 14695981039346656037;

  store<u32>(CHUNK_SIZES_PTR, 13);
  store<u32>(CHUNK_SIZES_PTR + 4, 37);
  store<u32>(CHUNK_SIZES_PTR + 8, 64);
  store<u32>(CHUNK_SIZES_PTR + 12, 127);

  for (let pass: i32 = 0; pass < 3; pass++) {
    resetRollingGroups();
    resetPatternTable();
    seedRng(0xCAFEBABE00000001 + <u64>pass * 0x9E3779B97F4A7C15);

    let arenaCursor: u32 = 0;
    const totalPats: i32 = 64 + pass * 16;

    for (let p: i32 = 0; p < totalPats; p++) {
      const rem = p & 3;
      const len: u32 = rem == 0 ? 8 : (rem == 1 ? 12 : (rem == 2 ? 16 : 24));
      generatePattern(p, len);
      // Plant a deliberate prefix-sharing pair to test bucket probing
      if (p > 0 && (p & 7) == 7) {
        const prevOff = load<u32>(PAT_OFF_BUF + <usize>(p - 1) * 4);
        const prevLen = load<u32>(PAT_LEN_BUF + <usize>(p - 1) * 4);
        if (prevLen == len) {
          for (let j: u32 = 0; j < len - 1; j++) {
            store<u8>(SCRATCH_PAT_PTR + <usize>j, load<u8>(PAT_ARENA_PTR + <usize>prevOff + <usize>j));
          }
        }
      }
      const id = addPattern(SCRATCH_PAT_PTR, len);
      if (id < 0 || id >= MAX_PATTERNS) return 0xDEAD0001;
      store<u32>(PAT_OFF_BUF + <usize>id * 4, arenaCursor);
      store<u32>(PAT_LEN_BUF + <usize>id * 4, len);
      arenaCursor += len;
    }

    const textLen: usize = 12288 + <usize>pass * 4096;
    if (textLen > TEXT_BUF_CAP) return 0xDEAD0002;
    generateTextCorpus(textLen, PAT_ARENA_PTR, PAT_OFF_BUF, PAT_LEN_BUF, numPatterns);

    const scanDigest = runStreamingScan(textLen, CHUNK_SIZES_PTR, 4);
    if (exactMatchCount == 0 || hashHitCount < exactMatchCount) return 0xDEAD0003;

    // Cross-check first 16 patterns against brute-force exact matcher
    for (let p: i32 = 0; p < 16; p++) {
      const pOff = load<u32>(PAT_OFF_BUF + <usize>p * 4);
      const pLen = load<u32>(PAT_LEN_BUF + <usize>p * 4);
      const expectedCnt = bruteForceCount(TEXT_BUF_PTR, textLen, PAT_ARENA_PTR + <usize>pOff, pLen);
      const gotCnt = load<u32>(PAT_MATCH_CNT_PTR + <usize>p * 4);
      if (expectedCnt != gotCnt) {
        return 0xDEAD000400000000 | <u64>p;
      }
    }

    hash = fnv1aU64(hash, scanDigest);
    hash = fnv1aU64(hash, exactMatchCount);
    hash = fnv1aU64(hash, hashHitCount);
    hash = fnv1aU64(hash, dualModFalseHits);
    for (let p: i32 = 0; p < numPatterns; p++) {
      hash = fnv1aU64(hash, <u64>load<u32>(PAT_MATCH_CNT_PTR + <usize>p * 4));
    }
  }

  return hash;
}
