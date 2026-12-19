import "./abort";
import {
  HOP,
  N_BINS,
  N_FFT,
  N_SAMPLES,
  PTR_FFT_RE,
  PTR_NOISE_PSD,
  fft256,
  initFftAndMcraTables,
  loadWindowedFrame,
  resetMcraState,
  updateMcraNoisePsd,
} from "./fft_mcra";
import "./abort";
import { computeAndApplyEphraimMalahGain, initBesselTable } from "./ephraim_malah";

const PTR_CLEAN_SIG: usize = memory.data(N_SAMPLES * 4);
const PTR_NOISY_SIG: usize = memory.data(N_SAMPLES * 4);
const PTR_OUT_SIG: usize = memory.data(N_SAMPLES * 4);

@inline
function fnvMix(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

function synthesizeNoisySpeech(noiseAmp: f32): void {
  const twoPi: f64 = 6.28318530717958647692;
  let rng: u32 = 0x9e3779b9;
  for (let i: i32 = 0; i < N_SAMPLES; i++) {
    const t: f64 = <f64>i / 16000.0;
    // Voiced formant-modulated speech burst with quiet pause regions for MCRA adaptation
    const burst: f64 = (i >= 1024 && i < 3584) || (i >= 4608 && i < 7168) ? 1.0 : 0.04;
    const f0: f64 = 145.0 + 18.0 * Math.sin(twoPi * 2.2 * t);
    const s1: f64 = 0.50 * Math.sin(twoPi * f0 * t);
    const s2: f64 = 0.30 * Math.sin(twoPi * 3.0 * f0 * t + 0.4);
    const s3: f64 = 0.18 * Math.sin(twoPi * 5.0 * f0 * t + 1.1);
    const clean: f32 = <f32>(burst * (s1 + s2 + s3));

    // Deterministic Irwin-Hall approximate Gaussian broadband hiss
    let uSum: u32 = 0;
    for (let j: i32 = 0; j < 4; j++) {
      rng = rng * 1664525 + 1013904223;
      uSum += (rng >>> 16) & 0xffff;
    }
    const noise: f32 = ((<f32>uSum / 65536.0) - 2.0) * noiseAmp;

    const off: usize = <usize>i << 2;
    store<f32>(PTR_CLEAN_SIG + off, clean);
    store<f32>(PTR_NOISY_SIG + off, clean + noise);
  }
}

function runDenoiserPass(alphaDD: f32, gainFloor: f32, initFloor: f32): void {
  resetMcraState(initFloor);
  for (let i: i32 = 0; i < N_SAMPLES; i += 4) {
    v128.store(PTR_OUT_SIG + (<usize>i << 2), f32x4.splat(0.0));
  }

  let frameIdx: i32 = 0;
  for (let pos: i32 = 0; pos + N_FFT <= N_SAMPLES; pos += HOP) {
    loadWindowedFrame(PTR_NOISY_SIG, pos);
    fft256(false);
    updateMcraNoisePsd(frameIdx);
    computeAndApplyEphraimMalahGain(alphaDD, gainFloor);
    fft256(true);

    // Overlap-add into output buffer using relaxed_madd
    for (let i: i32 = 0; i < N_FFT; i += 4) {
      const outOff: usize = PTR_OUT_SIG + (<usize>(pos + i) << 2);
      const cur = v128.load(outOff);
      const add = v128.load(PTR_FFT_RE + (<usize>i << 2));
      v128.store(outOff, f32x4.add(cur, add));
    }
    frameIdx++;
  }
}

export function benchmark(): u64 {
  initFftAndMcraTables();
  initBesselTable();

  let h: u64 = 14695981039346656037;
  const noiseLevels: StaticArray<f32> = [0.08, 0.18];
  const alphaLevels: StaticArray<f32> = [0.96, 0.985];

  for (let p: i32 = 0; p < 2; p++) {
    synthesizeNoisySpeech(noiseLevels[p]);
    runDenoiserPass(alphaLevels[p], 0.04, 0.15);

    let errSum: f64 = 0.0;
    for (let i: i32 = 256; i < N_SAMPLES - 256; i++) {
      const off: usize = <usize>i << 2;
      const outS: f32 = load<f32>(PTR_OUT_SIG + off);
      const clnS: f32 = load<f32>(PTR_CLEAN_SIG + off);
      const diff: f64 = <f64>(outS - clnS);
      errSum += diff * diff;
      const q: i64 = <i64>(outS * 100000.0);
      h = fnvMix(h, <u64>q);
    }
    for (let k: i32 = 0; k < N_BINS; k++) {
      const np: f32 = load<f32>(PTR_NOISE_PSD + (<usize>k << 2));
      h = fnvMix(h, <u64>(<i64>(np * 1000.0)));
    }
    h = fnvMix(h, <u64>(<i64>(errSum * 100.0)));
  }

  return h;
}
