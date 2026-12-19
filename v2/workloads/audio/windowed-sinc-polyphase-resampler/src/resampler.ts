import { besselI0, fabsD, PI_D, sinD, sqrtD, TWO_PI_D } from "./math_det";

export const NUM_PHASES: i32 = 64;
export const TAPS: i32 = 32;
export const HALF_TAPS: i32 = TAPS / 2; // 16

// (NUM_PHASES + 1) * TAPS floats = 65 * 32 * 4 = 8320 bytes (16-byte aligned in static memory)
export const COEFF_BANK: usize = memory.data((NUM_PHASES + 1) * TAPS * 4);
export const DELTA_BANK: usize = memory.data(NUM_PHASES * TAPS * 4);

/// Build a 64-phase, 32-tap Kaiser-windowed sinc polyphase filter bank.
/// Beta = 10.3 yields >100 dB stopband rejection.
/// `cutoffNorm` is the normalized cutoff relative to input Nyquist (e.g. 0.45 for upsampling,
/// or 0.45 * outRate / inRate for downsampling).
export function buildPolyphaseBank(cutoffNorm: f64, beta: f64): void {
  const i0Beta = besselI0(beta);
  const halfSpan = <f64>HALF_TAPS; // 16.0

  // Build phases 0 .. NUM_PHASES (inclusive; phase 64 is phase 0 shifted by -1 sample)
  for (let p: i32 = 0; p <= NUM_PHASES; p++) {
    const frac = <f64>p / <f64>NUM_PHASES; // in [0, 1]
    const rowPtr = COEFF_BANK + <usize>(p * TAPS * 4);
    let sum: f64 = 0.0;

    // Filter impulse response evaluated at x[idx - HALF_TAPS + 1 .. idx + HALF_TAPS]
    // for fractional offset `idx + frac`.
    for (let k: i32 = 0; k < TAPS; k++) {
      // Sample offset relative to center (k = HALF_TAPS - 1 is 0 - frac, k = HALF_TAPS is 1 - frac)
      const rel = <f64>(k - (HALF_TAPS - 1)) - frac;
      const sinc = fabsD(rel) < 1e-9
        ? 2.0 * cutoffNorm
        : sinD(TWO_PI_D * cutoffNorm * rel) / (PI_D * rel);
      const r = rel / halfSpan;
      const arg = 1.0 - r * r;
      const win = arg > 0.0 ? besselI0(beta * sqrtD(arg)) / i0Beta : 0.0;
      const w = sinc * win;
      store<f32>(rowPtr + <usize>(k * 4), <f32>w);
      sum += w;
    }

    // Normalize phase row to exact unity DC gain
    const invSum: f32 = <f32>(1.0 / sum);
    for (let k: i32 = 0; k < TAPS; k++) {
      const ptr = rowPtr + <usize>(k * 4);
      store<f32>(ptr, load<f32>(ptr) * invSum);
    }
  }

  // Precompute phase-to-phase delta table: delta[p][k] = coeff[p+1][k] - coeff[p][k]
  for (let p: i32 = 0; p < NUM_PHASES; p++) {
    const c0Ptr = COEFF_BANK + <usize>(p * TAPS * 4);
    const c1Ptr = COEFF_BANK + <usize>((p + 1) * TAPS * 4);
    const dPtr = DELTA_BANK + <usize>(p * TAPS * 4);
    for (let k: i32 = 0; k < TAPS; k += 4) {
      const off = <usize>(k * 4);
      const v0 = v128.load(c0Ptr + off);
      const v1 = v128.load(c1Ptr + off);
      v128.store(dPtr + off, f32x4.sub(v1, v0));
    }
  }
}

/// Resample `inLen` floats from `inPtr` into `outPtr` (up to `maxOut` samples)
/// at rate ratio `inRate / outRate` using 32-tap SIMD128 polyphase convolution
/// with linear phase interpolation across the 64-phase filter bank.
export function resampleSimd(
  inPtr: usize,
  inLen: i32,
  outPtr: usize,
  maxOut: i32,
  inRate: f64,
  outRate: f64
): i32 {
  const step: f64 = inRate / outRate;
  let pos: f64 = <f64>(HALF_TAPS - 1);
  const limit: f64 = <f64>(inLen - HALF_TAPS - 1);
  let outIdx: i32 = 0;

  while (pos < limit && outIdx < maxOut) {
    const baseIdx: i32 = <i32>pos;
    const frac: f64 = pos - <f64>baseIdx;
    const phaseScaled: f64 = frac * <f64>NUM_PHASES;
    let p: i32 = <i32>phaseScaled;
    if (p >= NUM_PHASES) p = NUM_PHASES - 1;
    const alpha: f32 = <f32>(phaseScaled - <f64>p);

    const xBase = inPtr + <usize>((baseIdx - (HALF_TAPS - 1)) * 4);
    const cBase = COEFF_BANK + <usize>(p * TAPS * 4);
    const dBase = DELTA_BANK + <usize>(p * TAPS * 4);

    // 32-tap dot product = 8 x 4-lane f32x4 MACs for both base phase & phase delta
    let accC = f32x4.splat(0.0);
    let accD = f32x4.splat(0.0);

    for (let k: i32 = 0; k < TAPS; k += 4) {
      const off = <usize>(k * 4);
      const xv = v128.load(xBase + off);
      const cv = v128.load(cBase + off);
      const dv = v128.load(dBase + off);
      accC = f32x4.add(accC, f32x4.mul(xv, cv));
      accD = f32x4.add(accD, f32x4.mul(xv, dv));
    }

    const sumC: f32 =
      f32x4.extract_lane(accC, 0) +
      f32x4.extract_lane(accC, 1) +
      f32x4.extract_lane(accC, 2) +
      f32x4.extract_lane(accC, 3);
    const sumD: f32 =
      f32x4.extract_lane(accD, 0) +
      f32x4.extract_lane(accD, 1) +
      f32x4.extract_lane(accD, 2) +
      f32x4.extract_lane(accD, 3);

    store<f32>(outPtr + <usize>(outIdx * 4), sumC + alpha * sumD);
    outIdx++;
    pos += step;
  }

  return outIdx;
}
