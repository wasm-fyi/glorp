// Deterministic SplitMix64 PRNG for granular jitter & cloud scheduling.

let rngState: u64 = 0x9E3779B97F4A7C15;

export function seedRng(seed: u64): void {
  rngState = seed;
}

export function nextU64(): u64 {
  rngState += 0x9E3779B97F4A7C15;
  let z = rngState;
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
  return z ^ (z >> 31);
}

// Uniform float in [0.0, 1.0)
export function nextUniform(): f64 {
  const bits = nextU64() >> 11; // 53-bit mantissa
  return (<f64>bits) / 9007199254740992.0;
}

// Bipolar float in [-1.0, 1.0)
export function nextBipolar(): f64 {
  return nextUniform() * 2.0 - 1.0;
}
