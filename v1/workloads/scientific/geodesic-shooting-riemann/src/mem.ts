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
  const q: i64 = <i64>Math.round(x * 1e8);
  h = fnvMixU64(h, <u64>q);
  const bits: u64 = x == 0.0 ? 0 : reinterpret<u64>(x);
  return fnvMixU64(h, bits);
}

@inline
export function getF64(base: usize, idx: i32): f64 {
  return load<f64>(base + <usize>(idx << 3));
}

@inline
export function setF64(base: usize, idx: i32, val: f64): void {
  store<f64>(base + <usize>(idx << 3), val);
}
