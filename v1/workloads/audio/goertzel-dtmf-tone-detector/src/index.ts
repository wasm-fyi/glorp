import {
  SAMPLE_RATE,
  BLOCK_SIZE,
  NUM_DTMF_BINS,
  initGoertzelCoeffs,
  getBinFreq,
  getBinEnergy,
  detectDtmfBlock
} from "./dtmf";

const TWO_PI: f64 = 6.28318530717958647692;
const FRAME_BUF: usize = memory.data(BLOCK_SIZE * 8);

// 16-digit keypad sequence: "18005550199*#ABCD" (17 digits)
const SEQ_LEN: i32 = 17;
const TEST_ROW: usize = memory.data<u8>([
  0, 2, 3, 3, 1, 1, 1, 3, 0, 2, 2, 3, 3, 0, 1, 2, 3
]);
const TEST_COL: usize = memory.data<u8>([
  0, 1, 1, 1, 1, 1, 1, 1, 0, 2, 2, 0, 2, 3, 3, 3, 3
]);
const EXPECTED_ASCII: usize = memory.data<u8>([
  49, 56, 48, 48, 53, 53, 53, 48, 49, 57, 57, 42, 35, 65, 66, 67, 68
]);

function mix64(h: u64, x: u64): u64 {
  h ^= x;
  h *= 0x100000001b3;
  h ^= h >> 33;
  h *= 0xff51afd7ed558ccd;
  h ^= h >> 33;
  return h;
}

function fillDtmfFrame(
  fRow: f64,
  fCol: f64,
  ampRow: f64,
  ampCol: f64,
  noiseAmp: f64,
  seed: u64
): void {
  let rng = seed;
  for (let i: i32 = 0; i < BLOCK_SIZE; i++) {
    rng ^= rng >> 12;
    rng ^= rng << 25;
    rng ^= rng >> 27;
    const u = (<f64>(rng & 0xFFFF)) / 32768.0 - 1.0;

    const t = (<f64>i) / SAMPLE_RATE;
    const s =
      ampRow * Math.sin(TWO_PI * fRow * t) +
      ampCol * Math.sin(TWO_PI * fCol * t + 0.35) +
      noiseAmp * u;
    store<f64>(FRAME_BUF + <usize>(i << 3), s);
  }
}

export function benchmark(): u64 {
  initGoertzelCoeffs();

  let checksum: u64 = 0xcbf29ce484222325;

  // Phase 1: Decode 17-digit sequence interleaved with silence guard intervals,
  // testing +/- 1.5% frequency drift and +3dB/-3dB twist variations.
  for (let step: i32 = 0; step < SEQ_LEN; step++) {
    const rIdx = <i32>load<u8>(TEST_ROW + <usize>step);
    const cIdx = <i32>load<u8>(TEST_COL + <usize>step);
    const expKey = <i32>load<u8>(EXPECTED_ASCII + <usize>step);

    const drift = 1.0 + 0.004 * (<f64>((step % 5) - 2));
    const fRow = getBinFreq(rIdx) * drift;
    const fCol = getBinFreq(cIdx + 4) * (2.0 - drift);
    const ampRow = (step & 1) == 0 ? 0.55 : 0.38;
    const ampCol = (step & 1) == 0 ? 0.38 : 0.55;

    fillDtmfFrame(fRow, fCol, ampRow, ampCol, 0.06, 0x9E3779B97F4A7C15 + <u64>step);
    const detected = detectDtmfBlock(FRAME_BUF);
    if (detected != expKey) {
      return 0xDEAD000600000000 | <u64>step;
    }
    checksum = mix64(checksum, <u64>detected);

    for (let b: i32 = 0; b < NUM_DTMF_BINS; b++) {
      const e = <u64>Math.round(getBinEnergy(b) * 16.0);
      checksum = mix64(checksum, e);
    }

    // Silence/noise inter-digit gap must decode to 0 (no false trigger)
    fillDtmfFrame(0.0, 0.0, 0.0, 0.0, 0.02, 0xA0761D6478BD642F + <u64>step);
    if (detectDtmfBlock(FRAME_BUF) != 0) {
      return 0xDEAD000600000100 | <u64>step;
    }
  }

  // Phase 2: Speech false-alarm rejection test (strong 2nd harmonic must fail guard check)
  for (let i: i32 = 0; i < BLOCK_SIZE; i++) {
    const t = (<f64>i) / SAMPLE_RATE;
    const speechLike =
      0.35 * Math.sin(TWO_PI * 697.0 * t) +
      0.30 * Math.sin(TWO_PI * 1394.0 * t) + // 2nd harmonic of 697 Hz
      0.35 * Math.sin(TWO_PI * 1209.0 * t) +
      0.28 * Math.sin(TWO_PI * 2418.0 * t);  // 2nd harmonic of 1209 Hz
    store<f64>(FRAME_BUF + <usize>(i << 3), speechLike);
  }
  if (detectDtmfBlock(FRAME_BUF) != 0) {
    return 0xDEAD000600000200;
  }

  return checksum;
}
