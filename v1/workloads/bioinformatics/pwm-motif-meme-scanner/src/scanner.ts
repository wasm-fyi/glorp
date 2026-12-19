import {
  NUM_MOTIFS,
  MAX_WIDTH,
  PWM_FWD,
  PWM_REV,
  MOTIF_THRESH,
  getMotifWidth,
  getPfmProb
} from "./pwm";

export const NUM_PROMOTERS: i32 = 12;
export const PROMOTER_LEN: i32 = 2048;

// Base-encoded DNA sequence buffer (0=A, 1=C, 2=G, 3=T)
const SEQ_BUF: usize = memory.data(PROMOTER_LEN);

// Hit table buffers (per-motif non-overlapping hit filter + hit record storage)
const MAX_HITS: i32 = 512;
const HIT_MOTIF: usize = memory.data(MAX_HITS * 4);
const HIT_POS: usize = memory.data(MAX_HITS * 4);
const HIT_STRAND: usize = memory.data(MAX_HITS);
const HIT_SCORE: usize = memory.data(MAX_HITS * 4);

function splitmix64(state: u64): u64 {
  let z = state + 0x9E3779B97F4A7C15;
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
  return z ^ (z >> 31);
}

function sampleBase(r: f64, pA: f64, pC: f64, pG: f64): u8 {
  if (r < pA) return 0;
  if (r < pA + pC) return 1;
  if (r < pA + pC + pG) return 2;
  return 3;
}

function generatePromoter(seqIdx: i32): void {
  let rng: u64 = 0x517CC1B727220A95 ^ (<u64>seqIdx * 0x9E3779B97F4A7C15);

  // Fill promoter with realistic AT-rich distal region and GC-rich CpG island proximal region (-500..0)
  for (let i: i32 = 0; i < PROMOTER_LEN; i++) {
    rng = splitmix64(rng);
    const u = (<f64>(rng & 0xFFFFFFFF)) / 4294967296.0;
    const isCpg = i >= 1200 && i < 1850;
    const pA = isCpg ? 0.19 : 0.275;
    const pC = isCpg ? 0.31 : 0.225;
    const pG = isCpg ? 0.31 : 0.225;
    store<u8>(SEQ_BUF + <usize>i, sampleBase(u, pA, pC, pG));
  }

  // Plant 6–9 realistic TFBS motifs sampled probabilistically from PFMs on + and - strands
  const numPlanted = 6 + (seqIdx % 4);
  for (let p: i32 = 0; p < numPlanted; p++) {
    rng = splitmix64(rng);
    const motif = <i32>((rng >> 16) % <u64>NUM_MOTIFS);
    const w = getMotifWidth(motif);
    const pos = 64 + ((p * 220 + <i32>((rng >> 24) & 127)) % (PROMOTER_LEN - w - 64));
    const revStrand = ((rng >> 8) & 1) == 1;

    for (let col: i32 = 0; col < w; col++) {
      rng = splitmix64(rng);
      const u = (<f64>(rng & 0xFFFFFFFF)) / 4294967296.0;
      const pA = getPfmProb(motif, col, 0);
      const pC = getPfmProb(motif, col, 1);
      const pG = getPfmProb(motif, col, 2);
      const base = sampleBase(u, pA, pC, pG);
      if (!revStrand) {
        store<u8>(SEQ_BUF + <usize>(pos + col), base);
      } else {
        store<u8>(SEQ_BUF + <usize>(pos + w - 1 - col), 3 - base);
      }
    }
  }
}

export function scanPromoters(): u64 {
  let checksum: u64 = 14695981039346656037;
  let totalHits: i32 = 0;

  for (let seqIdx: i32 = 0; seqIdx < NUM_PROMOTERS; seqIdx++) {
    generatePromoter(seqIdx);
    let hitCount: i32 = 0;

    for (let m: i32 = 0; m < NUM_MOTIFS; m++) {
      const w = getMotifWidth(m);
      const thresh = load<f32>(MOTIF_THRESH + <usize>(m << 2));
      const matBase = m * MAX_WIDTH * 4;
      const limit = PROMOTER_LEN - w;

      let lastPos: i32 = -100;
      let lastHitIdx: i32 = -1;

      for (let i: i32 = 0; i <= limit; i++) {
        let sFwd: f32 = 0.0;
        let sRev: f32 = 0.0;

        for (let col: i32 = 0; col < w; col++) {
          const b = <i32>load<u8>(SEQ_BUF + <usize>(i + col));
          const idx = matBase + (col << 2) + b;
          sFwd += load<f32>(PWM_FWD + <usize>(idx << 2));
          sRev += load<f32>(PWM_REV + <usize>(idx << 2));
        }

        const bestScore = sFwd >= sRev ? sFwd : sRev;
        if (bestScore >= thresh) {
          const strand: u8 = sFwd >= sRev ? 0 : 1;
          // Non-maximum overlap suppression within motif width w
          if (i - lastPos < w && lastHitIdx >= 0) {
            const prevScore = load<f32>(HIT_SCORE + <usize>(lastHitIdx << 2));
            if (bestScore > prevScore) {
              store<i32>(HIT_POS + <usize>(lastHitIdx << 2), i);
              store<u8>(HIT_STRAND + <usize>lastHitIdx, strand);
              store<f32>(HIT_SCORE + <usize>(lastHitIdx << 2), bestScore);
              lastPos = i;
            }
          } else if (hitCount < MAX_HITS) {
            store<i32>(HIT_MOTIF + <usize>(hitCount << 2), m);
            store<i32>(HIT_POS + <usize>(hitCount << 2), i);
            store<u8>(HIT_STRAND + <usize>hitCount, strand);
            store<f32>(HIT_SCORE + <usize>(hitCount << 2), bestScore);
            lastHitIdx = hitCount;
            lastPos = i;
            hitCount++;
          }
        }
      }
    }

    totalHits += hitCount;
    checksum ^= <u64>(<u32>hitCount);
    checksum *= 1099511628211;

    for (let h: i32 = 0; h < hitCount; h++) {
      const m = load<i32>(HIT_MOTIF + <usize>(h << 2));
      const pos = load<i32>(HIT_POS + <usize>(h << 2));
      const strand = <i32>load<u8>(HIT_STRAND + <usize>h);
      const qScore = <i32>Mathf.round(load<f32>(HIT_SCORE + <usize>(h << 2)) * 1000.0);
      const packed = (<u64>m << 40) | (<u64>strand << 32) | (<u64>pos << 16) | <u64>(<u32>qScore & 0xFFFF);
      checksum ^= packed;
      checksum *= 1099511628211;
    }
  }

  checksum ^= <u64>(<u32>totalHits);
  checksum *= 1099511628211;
  return checksum;
}
