// Deterministic multi-regime OHLCV market stream generator backed by linear memory.
// Layout per bar (32 bytes): [open:f64, high:f64, low:f64, close:f64]

export const NUM_BARS: i32 = 4096;
export const BAR_STRIDE: usize = 32;
export const BARS_PTR: usize = memory.data(NUM_BARS * 32);

@inline
function nextRandUnit(state: u64): u64 {
  state += 0x9e3779b97f4a7c15;
  let z = state;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

@inline
function u64ToSymUnit(x: u64): f64 {
  // Maps top 53 bits to [-1.0, 1.0)
  const u = <f64>(x >> 11) * (1.0 / 9007199254740992.0);
  return u * 2.0 - 1.0;
}

export function synthesizeBars(seed: u64, basePrice: f64, baseVol: f64): void {
  let rng = seed;
  let prevClose = basePrice;

  for (let i: i32 = 0; i < NUM_BARS; i++) {
    // 4 regimes of 1024 bars each: bull trend, mean-reverting range, crash + rebound, steady drift
    const regime = i >> 10;
    let drift: f64 = 0.0002;
    let volMult: f64 = 1.0;

    if (regime == 0) {
      drift = 0.00045;
      volMult = 0.9;
    } else if (regime == 1) {
      // Mean reversion toward 1.15 * basePrice
      drift = (basePrice * 1.15 - prevClose) * 0.0012;
      volMult = 1.1;
    } else if (regime == 2) {
      // Sharp sell-off in first 300 bars, then high-vol recovery
      const local = i & 1023;
      drift = local < 300 ? -0.0018 : 0.0011;
      volMult = 2.2;
    } else {
      drift = 0.00015;
      volMult = 0.75;
    }

    rng = nextRandUnit(rng);
    const n1 = u64ToSymUnit(rng);
    rng = nextRandUnit(rng);
    const n2 = u64ToSymUnit(rng);
    rng = nextRandUnit(rng);
    const n3 = u64ToSymUnit(rng);

    // Approximate bell-shaped innovation via sum of uniforms
    const ret = drift + baseVol * volMult * 0.577 * (n1 + n2 + n3 * 0.5);
    const open = prevClose * (1.0 + 0.12 * baseVol * n1);
    let close = open * Math.exp(ret);
    if (close < 0.01 * basePrice) close = 0.01 * basePrice;

    const wickUp = Math.abs(n2) * baseVol * volMult * 0.85 * open;
    const wickDn = Math.abs(n3) * baseVol * volMult * 0.85 * open;
    const high = (open > close ? open : close) + wickUp;
    const low = (open < close ? open : close) - wickDn;

    const ptr = BARS_PTR + (<usize>i * BAR_STRIDE);
    store<f64>(ptr, open);
    store<f64>(ptr + 8, high);
    store<f64>(ptr + 16, low > 0.001 ? low : 0.001);
    store<f64>(ptr + 24, close);
    prevClose = close;
  }
}
