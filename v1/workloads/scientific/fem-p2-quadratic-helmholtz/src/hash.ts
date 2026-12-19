export const FNV_OFFSET: u64 = 14695981039346656037;
export const FNV_PRIME: u64 = 1099511628211;

@inline
export function fnvMixU64(h: u64, v: u64): u64 {
  for (let i: i32 = 0; i < 8; i++) {
    h ^= (v >>> (i * 8)) & 0xff;
    h *= FNV_PRIME;
  }
  return h;
}

@inline
export function fnvMixF64(h: u64, x: f64): u64 {
  // Quantize to 1e-8 fixed-point + mix normalized IEEE-754 bits
  const q: i64 = <i64>Math.round(x * 1e8);
  h = fnvMixU64(h, <u64>q);
  const bits: u64 = x == 0.0 ? 0 : reinterpret<u64>(x);
  return fnvMixU64(h, bits);
}
