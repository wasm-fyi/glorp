@inline
export function fnv1a64u32(h: u64, v: u32): u64 {
  for (let s: u32 = 0; s < 32; s += 8) {
    h ^= <u64>((v >> s) & 0xff);
    h *= 1099511628211;
  }
  return h;
}

@inline
export function fnv1a64f64(h: u64, x: f64, scale: f64): u64 {
  let c: f64 = x;
  if (c > 1e6) c = 1e6;
  if (c < -1e6) c = -1e6;
  const q: i64 = <i64>(c * scale + (c >= 0.0 ? 0.5 : -0.5));
  h = fnv1a64u32(h, <u32>(<u64>q & 0xffffffff));
  h = fnv1a64u32(h, <u32>((<u64>q >> 32) & 0xffffffff));
  return h;
}

@inline
export function sigmoid(x: f64): f64 {
  if (x >= 0.0) {
    const z = Math.exp(-x);
    return 1.0 / (1.0 + z);
  }
  const z = Math.exp(x);
  return z / (1.0 + z);
}

@inline
export function log1pExp(x: f64): f64 {
  if (x >= 0.0) {
    return x + Math.log(1.0 + Math.exp(-x));
  }
  return Math.log(1.0 + Math.exp(x));
}
