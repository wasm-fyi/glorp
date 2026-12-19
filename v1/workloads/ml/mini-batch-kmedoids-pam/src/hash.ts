@inline
export function hashUpdateU32(h: u64, v: u32): u64 {
  h ^= <u64>v;
  h *= 1099511628211;
  return h;
}

@inline
export function hashUpdateF64(h: u64, v: f64): u64 {
  const q = <i64>Math.round(v * 1048576.0);
  h ^= <u64>q;
  h *= 1099511628211;
  return h;
}

@inline
export function hashDigest(h: u64): u64 {
  let z = h;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

const PTR_RNG: usize = memory.data(8);

@inline
export function rngSeed(seed: u64): void {
  store<u64>(PTR_RNG, seed);
}

@inline
export function rngNext(): u64 {
  const s = load<u64>(PTR_RNG) + 0x9e3779b97f4a7c15;
  store<u64>(PTR_RNG, s);
  let z = s;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

@inline
export function rngNextUnit(): f64 {
  const r = rngNext() >> 11;
  return <f64>r * (1.0 / 9007199254740992.0);
}
