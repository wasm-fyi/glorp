// Dual 64-bit mixing hashes for Kirsch-Mitzenmacher double hashing.

@inline
export function fmix64(k: u64): u64 {
  let x = k;
  x ^= x >> 33;
  x *= 0xFF51AFD7ED558CCD;
  x ^= x >> 33;
  x *= 0xC4CEB9FE1A85EC53;
  x ^= x >> 33;
  return x;
}

export function hashKeyPair(bufPtr: usize, len: u32, outPairPtr: usize): void {
  let h1: u64 = 14695981039346656037;
  let h2: u64 = 0x9E3779B97F4A7C15;

  for (let i: u32 = 0; i < len; i++) {
    const b = <u64>load<u8>(bufPtr + <usize>i);
    h1 = (h1 ^ b) * 1099511628211;
    h2 = (h2 + b * 0xBF58476D1CE4E5B9) ^ (h2 >> 27);
    h2 *= 0x94D049BB133111EB;
  }

  h1 = fmix64(h1 ^ (<u64>len * 0x517CC1B727220A95));
  h2 = fmix64(h2 ^ h1) | 1;
  store<u64>(outPairPtr, h1);
  store<u64>(outPairPtr + 8, h2);
}
