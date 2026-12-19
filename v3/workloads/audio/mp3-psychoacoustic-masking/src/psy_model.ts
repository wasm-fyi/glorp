import {
  FFT_N,
  HALF_N,
  HOP_N,
  NUM_PART,
  PART_STRIDE,
  NUM_SFB,
  SAMPLE_RATE,
  PART_START_PTR,
  PART_WIDTH_PTR,
  PART_ATH_PTR,
  PART_NORM_PTR,
  PART_TMN_PTR,
  SFB_BOUNDS_PTR,
  clampF32,
  lnF32,
  log10F32,
  pow10F32,
  sinF32,
} from "./tables";
import {
  FFT_RE_PTR,
  FFT_IM_PTR,
  BIN_ENERGY_PTR,
  BIN_UNPRED_PTR,
  fft1024,
  extractPolarAndUnpredictability,
  resetFftHistory,
} from "./fft";
import {
  applyHannWindowSimd,
  convolveSpreadingSimd,
  clampMaskingThresholdsSimd,
} from "./simd_spread";

@external("psy_tailcall", "allocate_bits_tailcall")
declare function allocateBitsTailcall(
  smrPtr: usize,
  bitsPtr: usize,
  nBands: i32,
  budget: i32
): u64;

const NUM_FRAMES: i32 = 48;
const AUDIO_LEN: i32 = (NUM_FRAMES - 1) * HOP_N + FFT_N;

const AUDIO_PCM_PTR: usize = memory.data(AUDIO_LEN * 4);
const PART_E_PTR: usize = memory.data(PART_STRIDE * 4);
const PART_W_PTR: usize = memory.data(PART_STRIDE * 4);
const ECB_PTR: usize = memory.data(PART_STRIDE * 4);
const CT_PTR: usize = memory.data(PART_STRIDE * 4);
const NB_PTR: usize = memory.data(PART_STRIDE * 4);
const NB_PREV_PTR: usize = memory.data(PART_STRIDE * 4);
const THR_PTR: usize = memory.data(PART_STRIDE * 4);

const SFB_SMR_PTR: usize = memory.data(NUM_SFB * 4);
const SFB_BITS_PTR: usize = memory.data(NUM_SFB * 4);

export function resetModelState(): void {
  resetFftHistory();
  memory.fill(PART_E_PTR, 0, PART_STRIDE * 4);
  memory.fill(PART_W_PTR, 0, PART_STRIDE * 4);
  memory.fill(ECB_PTR, 0, PART_STRIDE * 4);
  memory.fill(CT_PTR, 0, PART_STRIDE * 4);
  memory.fill(NB_PTR, 0, PART_STRIDE * 4);
  memory.fill(NB_PREV_PTR, 0, PART_STRIDE * 4);
  memory.fill(THR_PTR, 0, PART_STRIDE * 4);
  memory.fill(SFB_SMR_PTR, 0, NUM_SFB * 4);
  memory.fill(SFB_BITS_PTR, 0, NUM_SFB * 4);
}

/**
 * Generates deterministic multi-regime audio signal:
 *   Segment 0: pure 1 kHz + 2.5 kHz harmonic complex (high tonality -> high TMN)
 *   Segment 1: percussive transient burst (triggers pre-echo control)
 *   Segment 2: pink-shaped broadband noise + swept FM chirp (low tonality -> NMT)
 *   Segment 3: multi-chord harmonic cluster (440, 554, 659, 880 Hz)
 */
export function synthesizeTestSignal(): void {
  const TWO_PI: f32 = 6.283185307179586;
  let rng: u32 = 0x9e3779b9;
  for (let n: i32 = 0; n < AUDIO_LEN; n++) {
    const t: f32 = <f32>n / SAMPLE_RATE;
    rng ^= rng << 13;
    rng ^= rng >>> 17;
    rng ^= rng << 5;
    const white: f32 = (<f32>(<i32>(rng & 0xffff) - 32768)) / 32768.0;

    let sample: f32 = 0.0;
    const seg: i32 = (n * 4) / AUDIO_LEN;
    if (seg == 0) {
      sample =
        <f32>0.55 * sinF32(TWO_PI * <f32>1000.0 * t) +
        <f32>0.25 * sinF32(TWO_PI * <f32>2500.0 * t) +
        <f32>0.02 * white;
    } else if (seg == 1) {
      const localN = n - (AUDIO_LEN >> 2);
      const env: f32 = localN < 400 ? <f32>localN / <f32>400.0 : <f32>1.0 / (<f32>1.0 + <f32>0.008 * <f32>(localN - 400));
      sample = env * (<f32>0.7 * white + <f32>0.3 * sinF32(TWO_PI * <f32>3200.0 * t));
    } else if (seg == 2) {
      const fChirp: f32 = <f32>300.0 + <f32>5000.0 * (t - <f32>0.3);
      sample = <f32>0.35 * sinF32(TWO_PI * fChirp * t) + <f32>0.35 * white;
    } else {
      sample =
        <f32>0.30 * sinF32(TWO_PI * <f32>440.0 * t) +
        <f32>0.25 * sinF32(TWO_PI * <f32>554.37 * t) +
        <f32>0.22 * sinF32(TWO_PI * <f32>659.25 * t) +
        <f32>0.15 * sinF32(TWO_PI * <f32>880.0 * t) +
        <f32>0.03 * white;
    }
    store<f32>(AUDIO_PCM_PTR + (<usize>n << 2), sample * <f32>32767.0);
  }
}

export function runPsychoacousticModel(): u64 {
  let h: u64 = 14695981039346656037;
  let totalTonalSum: f64 = 0.0;
  let totalPeSum: f64 = 0.0;
  let tonalSeg0: f64 = 0.0;
  let tonalSeg2: f64 = 0.0;

  for (let frame: i32 = 0; frame < NUM_FRAMES; frame++) {
    const framePtr = AUDIO_PCM_PTR + (<usize>(frame * HOP_N) << 2);

    // 1. Hann window via relaxed_madd + 1024-pt FFT + polar unpredictability
    applyHannWindowSimd(framePtr, FFT_RE_PTR, FFT_IM_PTR);
    fft1024();
    extractPolarAndUnpredictability();

    // 2. Partition energy and weighted unpredictability grouping
    memory.fill(PART_E_PTR, 0, PART_STRIDE * 4);
    memory.fill(PART_W_PTR, 0, PART_STRIDE * 4);
    for (let b: i32 = 0; b < NUM_PART; b++) {
      const bOff = <usize>b << 2;
      const start = load<i32>(PART_START_PTR + bOff);
      const width = load<i32>(PART_WIDTH_PTR + bOff);
      let eSum: f32 = 0.0;
      let wSum: f32 = 0.0;
      for (let k: i32 = start; k < start + width; k++) {
        const kOff = <usize>k << 2;
        const ek = load<f32>(BIN_ENERGY_PTR + kOff);
        const ck = load<f32>(BIN_UNPRED_PTR + kOff);
        eSum += ek;
        wSum += ek * ck;
      }
      store<f32>(PART_E_PTR + bOff, eSum);
      store<f32>(PART_W_PTR + bOff, wSum);
    }

    // 3. Spreading-function matrix convolution (relaxed_madd)
    convolveSpreadingSimd(PART_E_PTR, PART_W_PTR, ECB_PTR, CT_PTR);

    // 4. Tonality index, SNR offset, and raw masking threshold nb[b]
    let frameTonality: f64 = 0.0;
    let framePe: f64 = 0.0;
    for (let b: i32 = 0; b < NUM_PART; b++) {
      const bOff = <usize>b << 2;
      const ecb = load<f32>(ECB_PTR + bOff);
      const ct = load<f32>(CT_PTR + bOff);
      const cb = ecb > 1e-12 ? clampF32(ct / ecb, 0.0005, 1.0) : 1.0;

      // ISO 11172-3 tonality index tb in [0, 1]
      const tb = clampF32(-0.299 - 0.43 * lnF32(cb), 0.0, 1.0);
      frameTonality += <f64>tb;

      const tmn = load<f32>(PART_TMN_PTR + bOff);
      const nmt: f32 = 5.5;
      const snrDb = tb * tmn + (1.0 - tb) * nmt;
      const norm = load<f32>(PART_NORM_PTR + bOff);
      const nb = ecb * pow10F32(-snrDb * 0.1) * norm;
      store<f32>(NB_PTR + bOff, nb);
    }

    // 5. Pre-echo clamp & ATH floor (relaxed_min / relaxed_max / relaxed_laneselect)
    clampMaskingThresholdsSimd(NB_PTR, NB_PREV_PTR, PART_ATH_PTR, THR_PTR);
    memory.copy(NB_PREV_PTR, NB_PTR, PART_STRIDE * 4);

    // Compute perceptual entropy & bin-level thresholds
    for (let b: i32 = 0; b < NUM_PART; b++) {
      const bOff = <usize>b << 2;
      const e = load<f32>(PART_E_PTR + bOff);
      const thr = load<f32>(THR_PTR + bOff);
      const w = load<i32>(PART_WIDTH_PTR + bOff);
      if (e > thr && thr > 1e-12) {
        framePe += <f64>w * <f64>log10F32(e / thr);
      }
    }

    // 6. Map 63 partition thresholds to 22 Layer-III scalefactor bands -> SMR_dB[sfb]
    for (let sfb: i32 = 0; sfb < NUM_SFB; sfb++) {
      const sOff = <usize>sfb << 2;
      const binLo = load<i32>(SFB_BOUNDS_PTR + sOff);
      const binHi = load<i32>(SFB_BOUNDS_PTR + sOff + 4);
      let sfbEnergy: f32 = 0.0;
      let sfbMaskMin: f32 = 1e30;

      for (let b: i32 = 0; b < NUM_PART; b++) {
        const bOff = <usize>b << 2;
        const pLo = load<i32>(PART_START_PTR + bOff);
        const pW = load<i32>(PART_WIDTH_PTR + bOff);
        const pHi = pLo + pW;
        if (pHi > binLo && pLo < binHi) {
          const thrPerBin = load<f32>(THR_PTR + bOff) / <f32>pW;
          if (thrPerBin < sfbMaskMin) sfbMaskMin = thrPerBin;
        }
      }

      for (let k: i32 = binLo; k < binHi; k++) {
        sfbEnergy += load<f32>(BIN_ENERGY_PTR + (<usize>k << 2));
      }
      const sfbMask = sfbMaskMin * <f32>(binHi - binLo);
      const ratio = sfbEnergy / (sfbMask > 1e-12 ? sfbMask : 1e-12);
      const smrDb = clampF32(10.0 * log10F32(ratio > 1e-6 ? ratio : 1e-6), -20.0, 96.0);
      store<f32>(SFB_SMR_PTR + sOff, smrDb);

      const qSmr = <i64>(smrDb * 100.0);
      h = (h ^ <u64>qSmr) * 1099511628211;
    }

    // 7. Tail-recursive MNR greedy bit allocator in Wasm 3.0 return_call module
    const bitBudget = 96 + (framePe > 200.0 ? 48 : 0);
    const allocHash = allocateBitsTailcall(SFB_SMR_PTR, SFB_BITS_PTR, NUM_SFB, bitBudget);
    h = (h ^ allocHash) * 1099511628211;

    totalTonalSum += frameTonality;
    totalPeSum += framePe;
    if (frame >= 4 && frame < 11) tonalSeg0 += frameTonality;
    if (frame >= 26 && frame < 34) tonalSeg2 += frameTonality;
  }

  // Invariant check: pure tonal harmonic segment has higher tonality than noisy chirp segment
  if (tonalSeg0 <= tonalSeg2 || totalPeSum <= 0.0 || totalTonalSum <= 0.0) {
    return 0;
  }

  const qPe = <u64><i64>(totalPeSum * 100.0);
  const qTon = <u64><i64>(totalTonalSum * 1000.0);
  h = (h ^ qPe) * 1099511628211;
  h = (h ^ qTon) * 1099511628211;
  return h;
}
