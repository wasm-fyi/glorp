// 16,384-sample source sample buffer with deterministic acoustic synthesis
// (harmonic pad + FM bell chime + plucked transient) and linear/cubic Hermite readers.

export const SOURCE_LEN: i32 = 16384;
export const SOURCE_MASK: i32 = SOURCE_LEN - 1;
const TWO_PI: f64 = 6.28318530717958647692;
const SAMPLE_RATE: f64 = 44100.0;

const SOURCE_BUF: usize = memory.data(SOURCE_LEN * 8);

export function initSourceBuffer(): void {
  for (let i: i32 = 0; i < SOURCE_LEN; i++) {
    const t = (<f64>i) / SAMPLE_RATE;

    // Layer 1: Warm evolving fifth chord pad (A2 + E3 + C#4)
    const pad =
      0.28 * Math.sin(TWO_PI * 110.0 * t) +
      0.20 * Math.sin(TWO_PI * 164.81 * t + 0.4) +
      0.16 * Math.sin(TWO_PI * 277.18 * t + 0.9);

    // Layer 2: FM metallic bell burst near middle of buffer
    const fmEnv = Math.exp(-Math.abs(t - 0.16) * 18.0);
    const mod = 1.6 * Math.sin(TWO_PI * 623.0 * t);
    const fmBell = 0.35 * fmEnv * Math.sin(TWO_PI * 440.0 * t + mod);

    // Layer 3: Pluck transient near start
    const pluckEnv = Math.exp(-t * 28.0);
    const pluck =
      0.30 * pluckEnv * (Math.sin(TWO_PI * 587.33 * t) + 0.5 * Math.sin(TWO_PI * 1174.66 * t));

    // Smooth boundary fade so wraparound loops click-free
    const edgeFade = Math.sin((<f64>i) * (3.141592653589793 / (<f64>SOURCE_LEN)));
    const s = (pad + fmBell + pluck) * (0.15 + 0.85 * edgeFade);
    store<f64>(SOURCE_BUF + <usize>(i << 3), s);
  }
}

export function readLinear(pos: f64): f64 {
  const i0 = (<i32>Math.floor(pos)) & SOURCE_MASK;
  const i1 = (i0 + 1) & SOURCE_MASK;
  const frac = pos - Math.floor(pos);
  const s0 = load<f64>(SOURCE_BUF + <usize>(i0 << 3));
  const s1 = load<f64>(SOURCE_BUF + <usize>(i1 << 3));
  return s0 + (s1 - s0) * frac;
}

export function readHermite4(pos: f64): f64 {
  const floorPos = Math.floor(pos);
  const idx = <i32>floorPos;
  const frac = pos - floorPos;

  const y0 = load<f64>(SOURCE_BUF + <usize>(((idx - 1) & SOURCE_MASK) << 3));
  const y1 = load<f64>(SOURCE_BUF + <usize>((idx & SOURCE_MASK) << 3));
  const y2 = load<f64>(SOURCE_BUF + <usize>(((idx + 1) & SOURCE_MASK) << 3));
  const y3 = load<f64>(SOURCE_BUF + <usize>(((idx + 2) & SOURCE_MASK) << 3));

  const c0 = y1;
  const c1 = 0.5 * (y2 - y0);
  const c2 = y0 - 2.5 * y1 + 2.0 * y2 - 0.5 * y3;
  const c3 = 0.5 * (y3 - y0) + 1.5 * (y1 - y2);
  return ((c3 * frac + c2) * frac + c1) * frac + c0;
}
