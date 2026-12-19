import "./abort";
import { AA_X, NUM_AA, blosum62, sampleBackgroundAA } from "./blosum62";
import {
  PROFILE_LEN,
  buildStripedPssm,
  scanProteinExact,
  scanProteinStripedSimd,
} from "./pssm_scan";

const NUM_QUERIES: i32 = 4;
const DB_SIZE: i32 = 160;
const MAX_SEQ_LEN: i32 = 224;

const QUERY_BUF_PTR: usize = memory.data(PROFILE_LEN);
const DB_SEQS_PTR: usize = memory.data(DB_SIZE * MAX_SEQ_LEN);
const DB_LENS_PTR: usize = memory.data(DB_SIZE * 4);

@inline
function xorshift64(s: u64): u64 {
  s ^= s << 13;
  s ^= s >> 7;
  s ^= s << 17;
  return s;
}

@inline
function fnv1a64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

function generateDatabase(seed: u64): void {
  let rng = seed;
  for (let i: i32 = 0; i < DB_SIZE; i++) {
    rng = xorshift64(rng);
    const len = 112 + <i32>(rng % 113); // 112..224 aa
    store<i32>(DB_LENS_PTR + <usize>(i * 4), len);
    const basePtr = DB_SEQS_PTR + <usize>(i * MAX_SEQ_LEN);

    for (let r: i32 = 0; r < len; r++) {
      rng = xorshift64(rng);
      if ((rng % 200) == 0) {
        store<u8>(basePtr + <usize>r, <u8>AA_X);
      } else {
        const aa = sampleBackgroundAA(<i32>(rng % 1000));
        store<u8>(basePtr + <usize>r, aa);
      }
    }
  }
}

function plantHomologs(seed: u64, qIdx: i32, queryPtr: usize): void {
  let rng = seed;
  // Plant 4 remote homologs per query at deterministic database slots
  for (let h: i32 = 0; h < 4; h++) {
    const dbIdx = (qIdx * 37 + h * 41 + 5) % DB_SIZE;
    const seqLen = load<i32>(DB_LENS_PTR + <usize>(dbIdx * 4));
    const basePtr = DB_SEQS_PTR + <usize>(dbIdx * MAX_SEQ_LEN);
    const offset = 16 + ((h * 11) % (seqLen - PROFILE_LEN - 16));

    for (let p: i32 = 0; p < PROFILE_LEN; p++) {
      rng = xorshift64(rng);
      const qaa = <i32>load<u8>(queryPtr + <usize>p);
      // 65% identity in core, 35% conservative substitution
      if ((rng % 100) < 35) {
        const cand = <i32>((rng >> 8) % <u64>NUM_AA);
        if (blosum62(qaa, cand) >= 0) {
          store<u8>(basePtr + <usize>(offset + p), <u8>cand);
        } else {
          store<u8>(basePtr + <usize>(offset + p), <u8>qaa);
        }
      } else {
        store<u8>(basePtr + <usize>(offset + p), <u8>qaa);
      }
    }
  }
}

export function benchmark(): u64 {
  let hash: u64 = 14695981039346656037;
  let totalHits: i32 = 0;
  let totalRescored: i32 = 0;

  generateDatabase(0x5052_4F54_4442_2026);

  let rng: u64 = 0x5155_4552_5930_0001;
  for (let q: i32 = 0; q < NUM_QUERIES; q++) {
    for (let p: i32 = 0; p < PROFILE_LEN; p++) {
      rng = xorshift64(rng);
      store<u8>(QUERY_BUF_PTR + <usize>p, sampleBackgroundAA(<i32>(rng % 1000)));
    }

    plantHomologs(0x484F_4D4F_0000_0000 + <u64>q * 7919, q, QUERY_BUF_PTR);
    buildStripedPssm(0x5053_534D_0000_0000 + <u64>q * 104729, QUERY_BUF_PTR);

    let queryBest: i32 = 0;
    for (let i: i32 = 0; i < DB_SIZE; i++) {
      const seqPtr = DB_SEQS_PTR + <usize>(i * MAX_SEQ_LEN);
      const seqLen = load<i32>(DB_LENS_PTR + <usize>(i * 4));

      const simdScore = scanProteinStripedSimd(seqPtr, seqLen);

      // Cross-verify SIMD128 striped pass against exact scalar DP on first 16 sequences per query
      if (i < 16 && simdScore < 127) {
        const exact = scanProteinExact(seqPtr, seqLen);
        if (simdScore != exact) {
          return 0xDEAD_0001_0000_0000 | (<u64>q << 16) | <u64>i;
        }
      }

      // High-scoring HSPs (or saturated i8) go through exact i16 rescoring
      let finalScore = simdScore;
      if (simdScore >= 72) {
        totalRescored++;
        finalScore = scanProteinExact(seqPtr, seqLen);
        if (finalScore >= 90) {
          totalHits++;
        }
      }

      if (finalScore > queryBest) queryBest = finalScore;
      hash = fnv1a64(hash, <u64>finalScore);
    }

    if (queryBest < 120) {
      return 0xDEAD_0002_0000_0000 | (<u64>q << 16) | <u64>queryBest;
    }
    hash = fnv1a64(hash, <u64>queryBest);
  }

  if (totalHits < 12) {
    return 0xDEAD_0003_0000_0000 | <u64>totalHits;
  }

  hash = fnv1a64(hash, <u64>totalHits);
  hash = fnv1a64(hash, <u64>totalRescored);
  return hash;
}
