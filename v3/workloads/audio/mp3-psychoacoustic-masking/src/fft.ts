import { FFT_N, HALF_N, TWIDDLE_COS_PTR, TWIDDLE_SIN_PTR, atan2F32, cosF32, sinF32 } from "./tables";

export const FFT_RE_PTR: usize = memory.data(FFT_N * 4);
export const FFT_IM_PTR: usize = memory.data(FFT_N * 4);

// Two-frame polar history for ISO 11172-3 spectral unpredictability prediction
export const MAG_CURR_PTR: usize = memory.data(HALF_N * 4);
export const MAG_PREV1_PTR: usize = memory.data(HALF_N * 4);
export const MAG_PREV2_PTR: usize = memory.data(HALF_N * 4);

export const PHI_CURR_PTR: usize = memory.data(HALF_N * 4);
export const PHI_PREV1_PTR: usize = memory.data(HALF_N * 4);
export const PHI_PREV2_PTR: usize = memory.data(HALF_N * 4);

export const BIN_ENERGY_PTR: usize = memory.data(HALF_N * 4);
export const BIN_UNPRED_PTR: usize = memory.data(HALF_N * 4);

export function resetFftHistory(): void {
  memory.fill(FFT_RE_PTR, 0, FFT_N * 4);
  memory.fill(FFT_IM_PTR, 0, FFT_N * 4);
  memory.fill(MAG_CURR_PTR, 0, HALF_N * 4);
  memory.fill(MAG_PREV1_PTR, 0, HALF_N * 4);
  memory.fill(MAG_PREV2_PTR, 0, HALF_N * 4);
  memory.fill(PHI_CURR_PTR, 0, HALF_N * 4);
  memory.fill(PHI_PREV1_PTR, 0, HALF_N * 4);
  memory.fill(PHI_PREV2_PTR, 0, HALF_N * 4);
  memory.fill(BIN_ENERGY_PTR, 0, HALF_N * 4);
  memory.fill(BIN_UNPRED_PTR, 0, HALF_N * 4);
}

// In-place radix-2 Cooley-Tukey 1024-point complex FFT
export function fft1024(): void {
  // Bit-reversal permutation
  let j: i32 = 0;
  for (let i: i32 = 0; i < FFT_N; i++) {
    if (i < j) {
      const pi = <usize>i << 2;
      const pj = <usize>j << 2;
      const tr = load<f32>(FFT_RE_PTR + pi);
      const ti = load<f32>(FFT_IM_PTR + pi);
      store<f32>(FFT_RE_PTR + pi, load<f32>(FFT_RE_PTR + pj));
      store<f32>(FFT_IM_PTR + pi, load<f32>(FFT_IM_PTR + pj));
      store<f32>(FFT_RE_PTR + pj, tr);
      store<f32>(FFT_IM_PTR + pj, ti);
    }
    let bit: i32 = HALF_N;
    while (bit > 0 && (j & bit) != 0) {
      j ^= bit;
      bit >>= 1;
    }
    j |= bit;
  }

  // Butterfly stages
  let step: i32 = 2;
  let twStep: i32 = HALF_N;
  while (step <= FFT_N) {
    const halfStep = step >> 1;
    for (let group: i32 = 0; group < FFT_N; group += step) {
      let twIdx: i32 = 0;
      for (let k: i32 = 0; k < halfStep; k++) {
        const wr = load<f32>(TWIDDLE_COS_PTR + (<usize>twIdx << 2));
        const wi = load<f32>(TWIDDLE_SIN_PTR + (<usize>twIdx << 2));
        const pEven = <usize>(group + k) << 2;
        const pOdd = <usize>(group + k + halfStep) << 2;

        const or = load<f32>(FFT_RE_PTR + pOdd);
        const oi = load<f32>(FFT_IM_PTR + pOdd);
        const tr = wr * or - wi * oi;
        const ti = wr * oi + wi * or;

        const er = load<f32>(FFT_RE_PTR + pEven);
        const ei = load<f32>(FFT_IM_PTR + pEven);

        store<f32>(FFT_RE_PTR + pEven, er + tr);
        store<f32>(FFT_IM_PTR + pEven, ei + ti);
        store<f32>(FFT_RE_PTR + pOdd, er - tr);
        store<f32>(FFT_IM_PTR + pOdd, ei - ti);

        twIdx += twStep;
      }
    }
    step <<= 1;
    twStep >>= 1;
  }
}

export function extractPolarAndUnpredictability(): void {
  // Shift history: prev2 <- prev1 <- curr
  memory.copy(MAG_PREV2_PTR, MAG_PREV1_PTR, HALF_N * 4);
  memory.copy(MAG_PREV1_PTR, MAG_CURR_PTR, HALF_N * 4);
  memory.copy(PHI_PREV2_PTR, PHI_PREV1_PTR, HALF_N * 4);
  memory.copy(PHI_PREV1_PTR, PHI_CURR_PTR, HALF_N * 4);

  for (let k: i32 = 0; k < HALF_N; k++) {
    const off = <usize>k << 2;
    const re = load<f32>(FFT_RE_PTR + off);
    const im = load<f32>(FFT_IM_PTR + off);
    const e = re * re + im * im;
    const r = Mathf.sqrt(e);
    const phi = atan2F32(im, re);

    store<f32>(BIN_ENERGY_PTR + off, e);
    store<f32>(MAG_CURR_PTR + off, r);
    store<f32>(PHI_CURR_PTR + off, phi);

    const r1 = load<f32>(MAG_PREV1_PTR + off);
    const r2 = load<f32>(MAG_PREV2_PTR + off);
    const p1 = load<f32>(PHI_PREV1_PTR + off);
    const p2 = load<f32>(PHI_PREV2_PTR + off);

    const rPred: f32 = <f32>2.0 * r1 - r2;
    const pPred: f32 = <f32>2.0 * p1 - p2;

    const absPred: f32 = rPred < 0.0 ? -rPred : rPred;
    const denom: f32 = r + absPred + <f32>1e-9;

    // Euclidean distance in complex plane between actual (re, im) and predicted (rPred, pPred)
    const diffR: f32 = re - rPred * cosF32(pPred);
    const diffI: f32 = im - rPred * sinF32(pPred);
    const dist: f32 = Mathf.sqrt(diffR * diffR + diffI * diffI);
    const c: f32 = dist / denom;
    store<f32>(BIN_UNPRED_PTR + off, c > <f32>1.0 ? <f32>1.0 : c);
  }
}
