import { FFT_N, NUM_PART, PART_STRIDE, SPRD_PTR, HANN_PTR } from "./tables";

/**
 * Applies Hann window to 1024-sample PCM frame using Wasm 3.0 f32x4.relaxed_madd
 * and zeroes imaginary buffer for real-to-complex FFT.
 */
export function applyHannWindowSimd(pcmPtr: usize, fftRePtr: usize, fftImPtr: usize): void {
  const zero = f32x4.splat(0.0);
  for (let i: i32 = 0; i < FFT_N; i += 4) {
    const off = <usize>i << 2;
    const s = v128.load(pcmPtr + off);
    const w = v128.load(HANN_PTR + off);
    const win = f32x4.relaxed_madd(s, w, zero);
    v128.store(fftRePtr + off, win);
    v128.store(fftImPtr + off, zero);
  }
}

/**
 * Convolves 63 partition energies `partEPtr` and weighted unpredictabilities `partWPtr`
 * with the 63x63 ISO 11172-3 Bark spreading matrix `SPRD_PTR` (padded to 64 stride)
 * using Wasm 3.0 f32x4.relaxed_madd.
 */
export function convolveSpreadingSimd(
  partEPtr: usize,
  partWPtr: usize,
  ecbPtr: usize,
  ctPtr: usize
): void {
  const zero = f32x4.splat(0.0);
  for (let i: i32 = 0; i < NUM_PART; i++) {
    const rowPtr = SPRD_PTR + (<usize>(i * PART_STRIDE) << 2);
    let accE = zero;
    let accC = zero;
    for (let j: i32 = 0; j < PART_STRIDE; j += 4) {
      const jOff = <usize>j << 2;
      const vs = v128.load(rowPtr + jOff);
      const ve = v128.load(partEPtr + jOff);
      const vw = v128.load(partWPtr + jOff);
      accE = f32x4.relaxed_madd(ve, vs, accE);
      accC = f32x4.relaxed_madd(vw, vs, accC);
    }
    const eSum =
      f32x4.extract_lane(accE, 0) +
      f32x4.extract_lane(accE, 1) +
      f32x4.extract_lane(accE, 2) +
      f32x4.extract_lane(accE, 3);
    const cSum =
      f32x4.extract_lane(accC, 0) +
      f32x4.extract_lane(accC, 1) +
      f32x4.extract_lane(accC, 2) +
      f32x4.extract_lane(accC, 3);
    const iOff = <usize>i << 2;
    store<f32>(ecbPtr + iOff, eSum);
    store<f32>(ctPtr + iOff, cSum);
  }
}

/**
 * Applies pre-echo temporal clamp (`min(nb, 2 * nb_prev)`) and ATH floor (`max(., ath)`)
 * across all 64-padded partitions using Wasm 3.0 relaxed_min, relaxed_max, and relaxed_laneselect.
 */
export function clampMaskingThresholdsSimd(
  nbPtr: usize,
  nbPrevPtr: usize,
  athPtr: usize,
  thrOutPtr: usize
): void {
  const two = f32x4.splat(2.0);
  const zero = f32x4.splat(0.0);
  for (let i: i32 = 0; i < PART_STRIDE; i += 4) {
    const off = <usize>i << 2;
    const nb = v128.load(nbPtr + off);
    const nbPrev = v128.load(nbPrevPtr + off);
    const ath = v128.load(athPtr + off);

    const preEchoBound = f32x4.relaxed_madd(nbPrev, two, zero);
    const preEchoClamped = f32x4.relaxed_min(nb, preEchoBound);
    const floored = f32x4.relaxed_max(preEchoClamped, ath);

    // Canonical 0/-1 mask: ensure finite positive floor even if prev was uninitialized
    const validPrev = f32x4.gt(nbPrev, zero);
    const selected = i32x4.relaxed_laneselect(floored, f32x4.relaxed_max(nb, ath), validPrev);
    v128.store(thrOutPtr + off, selected);
  }
}
