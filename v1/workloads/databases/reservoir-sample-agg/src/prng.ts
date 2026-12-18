// Deterministic xorshift64* PRNG for streaming reservoir sampling (zero-allocation).

let rngState: u64 = 0x9E3779B97F4A7C15;

@inline
export function prngSeed(seed: u64): void {
  rngState = seed == 0 ? 0x9E3779B97F4A7C15 : seed;
}

@inline
export function prngNextU64(): u64 {
  let x = rngState;
  x ^= x >> 12;
  x ^= x << 25;
  x ^= x >> 27;
  rngState = x;
  return x * 0x2545F4914F6CDD1D;
}

@inline
export function prngNextBounded(bound: u64): u64 {
  return prngNextU64() % bound;
}

@inline
export function prngNextUnitOpen01(): f64 {
  // Strictly positive uniform f64 in (0, 1] using 53 random mantissa bits
  const mant = (prngNextU64() >> 11) | 1;
  return <f64>mant * (1.0 / 9007199254740992.0);
}
