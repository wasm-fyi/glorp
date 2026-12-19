import { ALPHABET_SIZE, AA_X, NUM_AA, blosum62 } from "./blosum62";

export const PROFILE_LEN: i32 = 64; // 4 segments of 16 lanes
export const SEG_LEN: i32 = PROFILE_LEN / 16; // 4
export const MSA_DEPTH: i32 = 8;

// Static buffers for zero-allocation purity & idempotency
// Striped PSSM: 21 amino acids * 4 segments * 16 bytes = 1344 bytes
export const STRIPED_PSSM_PTR: usize = memory.data(ALPHABET_SIZE * SEG_LEN * 16);
// Unstriped PSSM (i16): 21 * 64 * 2 = 2688 bytes (for exact i16 rescoring & verification)
export const SCALAR_PSSM_PTR: usize = memory.data(ALPHABET_SIZE * PROFILE_LEN * 2);
const MSA_BUF_PTR: usize = memory.data(MSA_DEPTH * PROFILE_LEN);

// Scratch vector columns for striped scan (2 * SEG_LEN * 16 bytes)
const COL_A_PTR: usize = memory.data(SEG_LEN * 16);
const COL_B_PTR: usize = memory.data(SEG_LEN * 16);

@inline
function xorshift64(s: u64): u64 {
  s ^= s << 13;
  s ^= s >> 7;
  s ^= s << 17;
  return s;
}

/// Builds an 8-sequence remote-homolog MSA and derives a striped 21x64 PSSM
/// using BLOSUM62 evolutionary pseudocount blending.
export function buildStripedPssm(seed: u64, seedSeqPtr: usize): void {
  let rng = seed;

  // Row 0 of MSA is the query seed sequence
  for (let p: i32 = 0; p < PROFILE_LEN; p++) {
    const aa = load<u8>(seedSeqPtr + <usize>p);
    store<u8>(MSA_BUF_PTR + <usize>p, aa);
  }

  // Rows 1..7 are diverged homologs preserving conserved catalytic/structural motifs
  for (let m: i32 = 1; m < MSA_DEPTH; m++) {
    const rowOff = <usize>(m * PROFILE_LEN);
    for (let p: i32 = 0; p < PROFILE_LEN; p++) {
      rng = xorshift64(rng);
      const qaa = <i32>load<u8>(seedSeqPtr + <usize>p);
      // Conserved motif cores at positions [12..22] and [40..50]
      const inCore = (p >= 12 && p < 22) || (p >= 40 && p < 50);
      const mutThresh: u64 = inCore ? 15 : 42;
      let aa = qaa;
      if ((rng % 100) < mutThresh) {
        // Conservative substitution biased toward positive BLOSUM62 pairs
        let bestAa = qaa;
        let bestScore: i32 = -99;
        for (let t: i32 = 0; t < 4; t++) {
          rng = xorshift64(rng);
          const cand = <i32>(rng % <u64>NUM_AA);
          const sc = blosum62(qaa, cand);
          if (sc > bestScore) {
            bestScore = sc;
            bestAa = cand;
          }
        }
        aa = bestAa;
      }
      store<u8>(MSA_BUF_PTR + rowOff + <usize>p, <u8>aa);
    }
  }

  // Compute BLOSUM62-weighted position-specific scores and pack into striped 16-lane layout
  for (let p: i32 = 0; p < PROFILE_LEN; p++) {
    const seg = p % SEG_LEN;
    const lane = p / SEG_LEN;

    for (let aa: i32 = 0; aa < ALPHABET_SIZE; aa++) {
      let weightedSum: i32 = 0;
      if (aa == AA_X) {
        weightedSum = -8; // -1 * 8
      } else {
        for (let m: i32 = 0; m < MSA_DEPTH; m++) {
          const obs = <i32>load<u8>(MSA_BUF_PTR + <usize>(m * PROFILE_LEN + p));
          // Query row gets 2x weight
          const w = m == 0 ? 2 : 1;
          weightedSum += w * blosum62(obs, aa);
        }
        // Divide by total weight (9), rounded toward nearest
        weightedSum = (weightedSum >= 0) ? ((weightedSum + 4) / 9) : ((weightedSum - 4) / 9);
      }

      // Clamp to [-8, 12] so i8x16 signed saturated DP accumulates accurately up to 127
      if (weightedSum < -8) weightedSum = -8;
      if (weightedSum > 12) weightedSum = 12;

      store<i16>(SCALAR_PSSM_PTR + <usize>((aa * PROFILE_LEN + p) * 2), <i16>weightedSum);
      const stripedIdx = (aa * SEG_LEN + seg) * 16 + lane;
      store<i8>(STRIPED_PSSM_PTR + <usize>stripedIdx, <i8>weightedSum);
    }
  }
}

/// Striped SIMD128 ungapped PSSM scan scoring 16 profile positions per SIMD instruction.
/// Returns saturated i8 peak score (up to 127).
export function scanProteinStripedSimd(seqPtr: usize, seqLen: i32): i32 {
  const zero = i8x16.splat(0);
  for (let s: i32 = 0; s < SEG_LEN; s++) {
    v128.store(COL_A_PTR + <usize>(s * 16), zero);
  }

  let vMax = zero;
  let curPtr = COL_A_PTR;
  let nxtPtr = COL_B_PTR;

  for (let r: i32 = 0; r < seqLen; r++) {
    const aa = <i32>load<u8>(seqPtr + <usize>r);
    const pssmBase = STRIPED_PSSM_PTR + <usize>(aa * SEG_LEN * 16);

    // For s = 0, shift last segment of previous column up by 1 lane (inserting 0 at lane 0)
    const prevLast = v128.load(curPtr + <usize>((SEG_LEN - 1) * 16));
    let vPrev = v128.shuffle<u8>(
      prevLast,
      zero,
      16, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14
    );

    // Unrolled 4-segment striped update (64 profile positions in 4 SIMD iterations)
    for (let s: i32 = 0; s < SEG_LEN; s++) {
      const vScore = v128.load(pssmBase + <usize>(s * 16));
      let vH = i8x16.add_sat_s(vPrev, vScore);
      vH = i8x16.max_s(vH, zero);
      vMax = i8x16.max_s(vMax, vH);
      v128.store(nxtPtr + <usize>(s * 16), vH);
      vPrev = v128.load(curPtr + <usize>(s * 16));
    }

    const tmp = curPtr;
    curPtr = nxtPtr;
    nxtPtr = tmp;
  }

  // Horizontal max across 16 i8 lanes using sign-extended i16x8 reduction
  const lo = i16x8.extend_low_i8x16_s(vMax);
  const hi = i16x8.extend_high_i8x16_s(vMax);
  const m8 = i16x8.max_s(lo, hi);
  const m4 = i16x8.max_s(m8, v128.shuffle<i16>(m8, m8, 4, 5, 6, 7, 0, 1, 2, 3));
  const m2 = i16x8.max_s(m4, v128.shuffle<i16>(m4, m4, 2, 3, 0, 1, 4, 5, 6, 7));
  const a0 = i16x8.extract_lane_s(m2, 0);
  const a1 = i16x8.extract_lane_s(m2, 1);
  return a0 > a1 ? a0 : a1;
}

/// Exact i16 ungapped PSSM rescorer (also used to verify SIMD128 pass when score < 127).
export function scanProteinExact(seqPtr: usize, seqLen: i32): i32 {
  let prevRow = COL_A_PTR; // reuse scratch (64 * 2 = 128 bytes fits easily)
  let best: i32 = 0;

  for (let p: i32 = 0; p < PROFILE_LEN; p++) {
    store<i16>(prevRow + <usize>(p * 2), 0);
  }

  for (let r: i32 = 0; r < seqLen; r++) {
    const aa = <i32>load<u8>(seqPtr + <usize>r);
    const rowOff = aa * PROFILE_LEN;
    for (let p: i32 = PROFILE_LEN - 1; p >= 0; p--) {
      const prev = p > 0 ? <i32>load<i16>(prevRow + <usize>((p - 1) * 2)) : 0;
      const sc = <i32>load<i16>(SCALAR_PSSM_PTR + <usize>((rowOff + p) * 2));
      let val = prev + sc;
      if (val < 0) val = 0;
      if (val > best) best = val;
      store<i16>(prevRow + <usize>(p * 2), <i16>val);
    }
  }
  return best;
}
