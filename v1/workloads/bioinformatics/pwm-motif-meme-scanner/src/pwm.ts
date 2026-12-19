// Position Weight Matrix (PWM) builder, reverse-complement matrix generator,
// and exact dynamic-programming null-distribution p-value threshold solver.

export const NUM_MOTIFS: i32 = 8;
export const MAX_WIDTH: i32 = 16;

// Motif widths for 8 vertebrate transcription factors (JASPAR/MEME style):
// 0: TBP (TATA-box, W=8)
// 1: NFKB1 (W=10)
// 2: TP53 half-site (W=10)
// 3: AP1 / JUN-FOS (W=7)
// 4: SP1 GC-box (W=9)
// 5: CTCF core (W=14)
// 6: MYC E-box (W=6)
// 7: CREB1 (W=8)
export const MOTIF_WIDTHS: usize = memory.data<i32>([8, 10, 10, 7, 9, 14, 6, 8]);

// Offsets into MOTIF_PFM_DATA (each motif has 4 * W u8 percentages summing to 100 per col).
// Stored column-major: col * 4 + base (0=A, 1=C, 2=G, 3=T).
export const MOTIF_OFFSETS: usize = memory.data<i32>([
  0,    // 8*4 = 32
  32,   // 10*4 = 40 -> 72
  72,   // 10*4 = 40 -> 112
  112,  // 7*4 = 28 -> 140
  140,  // 9*4 = 36 -> 176
  176,  // 14*4 = 56 -> 232
  232,  // 6*4 = 24 -> 256
  256   // 8*4 = 32 -> 288
]);

// Position Frequency Matrices (percentages 0..100, column-major A, C, G, T)
const MOTIF_PFM_DATA: usize = memory.data<u8>([
  // 0: TBP (TATAWAAR, W=8)
  15,  5,  5, 75,   // T
  90,  3,  2,  5,   // A
   4,  3,  3, 90,   // T
  88,  2,  2,  8,   // A
  52,  3,  3, 42,   // W (A/T)
  85,  4,  4,  7,   // A
  55,  5, 35,  5,   // R (A/G)
  40, 15, 35, 10,   // A/G

  // 1: NFKB1 (GGGRNWYYCC, W=10)
   4,  3, 90,  3,   // G
   3,  2, 92,  3,   // G
   5,  4, 88,  3,   // G
  45,  5, 45,  5,   // R
  25, 25, 25, 25,   // N
  45,  5,  5, 45,   // W
   4, 48,  4, 44,   // Y
   3, 52,  3, 42,   // Y
   2, 92,  3,  3,   // C
   3, 90,  3,  4,   // C

  // 2: TP53 half-site (RRRCWWGYYY, W=10)
  44,  6, 44,  6,   // R
  48,  4, 44,  4,   // R
  42,  5, 48,  5,   // R
   3, 91,  3,  3,   // C
  46,  4,  4, 46,   // W
  45,  5,  5, 45,   // W
   2,  3, 92,  3,   // G
   4, 46,  4, 46,   // Y
   5, 45,  5, 45,   // Y
   5, 42,  5, 48,   // Y

  // 3: AP1 / JUN-FOS (TGANTCA, W=7)
   4,  4,  4, 88,   // T
   3,  2, 92,  3,   // G
  90,  3,  3,  4,   // A
  24, 26, 26, 24,   // N
   3,  4,  3, 90,   // T
   4, 90,  3,  3,   // C
  86,  5,  4,  5,   // A

  // 4: SP1 (GGGGCGGGG, W=9)
   5,  5, 85,  5,   // G
   3,  4, 90,  3,   // G
   2,  3, 93,  2,   // G
   3,  3, 91,  3,   // G
   3, 88,  5,  4,   // C
   2,  2, 94,  2,   // G
   3,  4, 90,  3,   // G
   4,  6, 86,  4,   // G
   8, 12, 74,  6,   // G

  // 5: CTCF (CCGCGNGGNGGCAG, W=14)
   6, 82,  6,  6,   // C
   4, 88,  4,  4,   // C
   5,  5, 85,  5,   // G
   3, 90,  4,  3,   // C
   4,  4, 88,  4,   // G
  22, 28, 28, 22,   // N
   4,  4, 89,  3,   // G
   3,  3, 91,  3,   // G
  25, 25, 25, 25,   // N
   4,  4, 89,  3,   // G
   3,  3, 91,  3,   // G
   4, 88,  4,  4,   // C
  86,  4,  5,  5,   // A
   6,  6, 82,  6,   // G

  // 6: MYC E-box (CACGTG, W=6)
   3, 91,  3,  3,   // C
  92,  2,  3,  3,   // A
   2, 93,  2,  3,   // C
   2,  2, 94,  2,   // G
   3,  3,  2, 92,   // T
   3,  3, 91,  3,   // G

  // 7: CREB1 (TGACGTCA, W=8)
   4,  4,  4, 88,   // T
   3,  3, 91,  3,   // G
  90,  3,  3,  4,   // A
   3, 90,  4,  3,   // C
   3,  4, 90,  3,   // G
   4,  3,  3, 90,   // T
   3, 91,  3,  3,   // C
  88,  4,  4,  4    // A
]);

// Genomic background base frequencies: A=0.275, C=0.225, G=0.225, T=0.275
const BG_PROBS: usize = memory.data<f64>([0.275, 0.225, 0.225, 0.275]);

// Forward & reverse-complement log2-odds PWM tables: NUM_MOTIFS * MAX_WIDTH * 4 * sizeof(f32)
export const PWM_FWD: usize = memory.data(NUM_MOTIFS * MAX_WIDTH * 4 * 4);
export const PWM_REV: usize = memory.data(NUM_MOTIFS * MAX_WIDTH * 4 * 4);

// Computed log-odds thresholds for each motif at target p-value
export const MOTIF_THRESH: usize = memory.data(NUM_MOTIFS * 4);
// Precomputed null p-value scale and min discretized scores for score->p-value lookup
export const MOTIF_DP_SCALE: f64 = 20.0;
const DP_MAX_BINS: i32 = 1024;
const DP_CURR: usize = memory.data(DP_MAX_BINS * 8);
const DP_NEXT: usize = memory.data(DP_MAX_BINS * 8);
const DISC_SCORES: usize = memory.data(MAX_WIDTH * 4 * 4);

// Deterministic IEEE-754 log2 without libm/host math variance
function log2Det(x: f64): f64 {
  const bits = reinterpret<u64>(x);
  const exp = <i32>((bits >> 52) & 0x7FF) - 1023;
  const mantBits = (bits & 0x000FFFFFFFFFFFFF) | 0x3FF0000000000000;
  const m = reinterpret<f64>(mantBits);
  const u = (m - 1.0) / (m + 1.0);
  const u2 = u * u;
  const series = u * (1.0 + u2 * (1.0 / 3.0 + u2 * (1.0 / 5.0 + u2 * (1.0 / 7.0 + u2 * (1.0 / 9.0 + u2 * (1.0 / 11.0))))));
  const lnM = 2.0 * series;
  const INV_LN2: f64 = 1.44269504088896340736;
  return <f64>exp + lnM * INV_LN2;
}

export function getMotifWidth(m: i32): i32 {
  return load<i32>(MOTIF_WIDTHS + <usize>(m << 2));
}

export function getPfmProb(m: i32, col: i32, base: i32): f64 {
  const off = load<i32>(MOTIF_OFFSETS + <usize>(m << 2));
  const pct = <f64>load<u8>(MOTIF_PFM_DATA + <usize>(off + (col << 2) + base));
  const bg = load<f64>(BG_PROBS + <usize>(base << 3));
  const pseudo: f64 = 0.8;
  return (pct + pseudo * bg) / (100.0 + pseudo);
}

export function buildAllPwms(pThresh: f64): u64 {
  let checksum: u64 = 14695981039346656037;

  for (let m: i32 = 0; m < NUM_MOTIFS; m++) {
    const w = getMotifWidth(m);
    const pfmOff = load<i32>(MOTIF_OFFSETS + <usize>(m << 2));
    const matBase = m * MAX_WIDTH * 4;

    // 1. Build 4xW forward and reverse-complement log-odds matrices
    for (let col: i32 = 0; col < w; col++) {
      for (let b: i32 = 0; b < 4; b++) {
        const pct = <f64>load<u8>(MOTIF_PFM_DATA + <usize>(pfmOff + (col << 2) + b));
        const bg = load<f64>(BG_PROBS + <usize>(b << 3));
        const pseudo: f64 = 0.8;
        const prob = (pct + pseudo * bg) / (100.0 + pseudo);
        const lo = <f32>log2Det(prob / bg);

        const fwdIdx = matBase + (col << 2) + b;
        store<f32>(PWM_FWD + <usize>(fwdIdx << 2), lo);

        // Reverse complement: column (w - 1 - col), base (3 - b)
        const rcCol = w - 1 - col;
        const rcBase = 3 - b;
        const revIdx = matBase + (rcCol << 2) + rcBase;
        store<f32>(PWM_REV + <usize>(revIdx << 2), lo);

        const q = <i32>Mathf.round(lo * 1000.0);
        checksum ^= <u64>(<u32>q);
        checksum *= 1099511628211;
      }
    }

    // 2. Exact MEME/FIMO-style DP over discretized integer scores for null p-value threshold
    let totalMin: i32 = 0;
    let totalMax: i32 = 0;
    for (let col: i32 = 0; col < w; col++) {
      let colMin: i32 = 1000000;
      let colMax: i32 = -1000000;
      for (let b: i32 = 0; b < 4; b++) {
        const lo = <f64>load<f32>(PWM_FWD + <usize>((matBase + (col << 2) + b) << 2));
        const ds = <i32>Math.round(lo * MOTIF_DP_SCALE);
        store<i32>(DISC_SCORES + <usize>(((col << 2) + b) << 2), ds);
        if (ds < colMin) colMin = ds;
        if (ds > colMax) colMax = ds;
      }
      totalMin += colMin;
      totalMax += colMax;
    }

    const span = totalMax - totalMin + 1;
    // Clamp span safely inside DP_MAX_BINS
    const bins = span < DP_MAX_BINS ? span : DP_MAX_BINS;

    for (let i: i32 = 0; i < bins; i++) {
      store<f64>(DP_CURR + <usize>(i << 3), 0.0);
    }
    store<f64>(DP_CURR + <usize>((-totalMin) << 3), 1.0);

    // Convolve PMF across motif columns under background distribution
    let runMin: i32 = 0;
    let runMax: i32 = 0;
    for (let col: i32 = 0; col < w; col++) {
      let cMin: i32 = 1000000;
      let cMax: i32 = -1000000;
      for (let b: i32 = 0; b < 4; b++) {
        const ds = load<i32>(DISC_SCORES + <usize>(((col << 2) + b) << 2));
        if (ds < cMin) cMin = ds;
        if (ds > cMax) cMax = ds;
      }
      const nextMin = runMin + cMin;
      const nextMax = runMax + cMax;
      for (let i: i32 = nextMin - totalMin; i <= nextMax - totalMin; i++) {
        if (i >= 0 && i < bins) {
          store<f64>(DP_NEXT + <usize>(i << 3), 0.0);
        }
      }

      for (let s: i32 = runMin; s <= runMax; s++) {
        const curIdx = s - totalMin;
        if (curIdx < 0 || curIdx >= bins) continue;
        const pCur = load<f64>(DP_CURR + <usize>(curIdx << 3));
        if (pCur == 0.0) continue;
        for (let b: i32 = 0; b < 4; b++) {
          const ds = load<i32>(DISC_SCORES + <usize>(((col << 2) + b) << 2));
          const nxtIdx = curIdx + ds;
          if (nxtIdx >= 0 && nxtIdx < bins) {
            const bg = load<f64>(BG_PROBS + <usize>(b << 3));
            const prev = load<f64>(DP_NEXT + <usize>(nxtIdx << 3));
            store<f64>(DP_NEXT + <usize>(nxtIdx << 3), prev + pCur * bg);
          }
        }
      }

      for (let i: i32 = nextMin - totalMin; i <= nextMax - totalMin; i++) {
        if (i >= 0 && i < bins) {
          store<f64>(DP_CURR + <usize>(i << 3), load<f64>(DP_NEXT + <usize>(i << 3)));
        }
      }
      runMin = nextMin;
      runMax = nextMax;
    }

    // Walk right-tail cumulative p-value from highest score downward
    let tailP: f64 = 0.0;
    let bestBin: i32 = bins - 1;
    for (let i: i32 = bins - 1; i >= 0; i--) {
      tailP += load<f64>(DP_CURR + <usize>(i << 3));
      if (tailP <= pThresh) {
        bestBin = i;
      } else {
        break;
      }
    }
    const threshScore = <f32>((<f64>(bestBin + totalMin)) / MOTIF_DP_SCALE);
    store<f32>(MOTIF_THRESH + <usize>(m << 2), threshScore);

    checksum ^= <u64>(<u32>(bestBin + totalMin));
    checksum *= 1099511628211;
  }

  return checksum;
}
