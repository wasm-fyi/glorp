// Precomputed 1024-entry window lookup tables (Hann, Tukey-0.5, Blackman)
// with linear interpolation for artifact-free grain envelopes.

export const WIN_LUT_SIZE: i32 = 1024;
export const WIN_HANN: i32 = 0;
export const WIN_TUKEY: i32 = 1;
export const WIN_BLACKMAN: i32 = 2;

const TWO_PI: f64 = 6.28318530717958647692;
const HANN_LUT: usize = memory.data((WIN_LUT_SIZE + 1) * 8);
const TUKEY_LUT: usize = memory.data((WIN_LUT_SIZE + 1) * 8);
const BLACKMAN_LUT: usize = memory.data((WIN_LUT_SIZE + 1) * 8);

export function initWindowTables(): void {
  const denom = <f64>WIN_LUT_SIZE;
  const alpha = 0.5;
  for (let i: i32 = 0; i <= WIN_LUT_SIZE; i++) {
    const p = (<f64>i) / denom;
    // 1. Hann window
    const hann = 0.5 * (1.0 - Math.cos(TWO_PI * p));
    store<f64>(HANN_LUT + <usize>(i << 3), hann);

    // 2. Tukey (tapered cosine, alpha = 0.5)
    let tukey: f64 = 1.0;
    if (p < alpha * 0.5) {
      tukey = 0.5 * (1.0 + Math.cos(TWO_PI * (p / alpha - 0.5)));
    } else if (p > 1.0 - alpha * 0.5) {
      tukey = 0.5 * (1.0 + Math.cos(TWO_PI * ((p - 1.0) / alpha + 0.5)));
    }
    store<f64>(TUKEY_LUT + <usize>(i << 3), tukey);

    // 3. Blackman window
    const bm =
      0.42 -
      0.5 * Math.cos(TWO_PI * p) +
      0.08 * Math.cos(2.0 * TWO_PI * p);
    store<f64>(BLACKMAN_LUT + <usize>(i << 3), bm > 0.0 ? bm : 0.0);
  }
}

export function evalWindow(winType: i32, phase: f64): f64 {
  if (phase <= 0.0 || phase >= 1.0) return 0.0;
  const scaled = phase * (<f64>WIN_LUT_SIZE);
  const idx = <i32>scaled;
  const frac = scaled - (<f64>idx);

  let basePtr = HANN_LUT;
  if (winType == WIN_TUKEY) basePtr = TUKEY_LUT;
  else if (winType == WIN_BLACKMAN) basePtr = BLACKMAN_LUT;

  const off = <usize>(idx << 3);
  const v0 = load<f64>(basePtr + off);
  const v1 = load<f64>(basePtr + off + 8);
  return v0 + (v1 - v0) * frac;
}
