// Static memory helpers, PRNG, FNV-1a hashing, and strict ASCII integer helpers.

export function copyBytes(dst: usize, src: usize, len: i32): void {
  for (let i: i32 = 0; i < len; i++) {
    store<u8>(dst + <usize>i, load<u8>(src + <usize>i));
  }
}

export function bytesEqual(a: usize, b: usize, len: i32): bool {
  for (let i: i32 = 0; i < len; i++) {
    if (load<u8>(a + <usize>i) != load<u8>(b + <usize>i)) return false;
  }
  return true;
}

export function fnv1aBytes(h: u64, ptr: usize, len: i32): u64 {
  for (let i: i32 = 0; i < len; i++) {
    h ^= <u64>load<u8>(ptr + <usize>i);
    h *= 0x100000001b3;
  }
  return h;
}

export function fnv1aU64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 0x100000001b3;
  h ^= h >>> 33;
  h *= 0xff51afd7ed558ccd;
  h ^= h >>> 33;
  return h;
}

export function splitmix64(statePtr: usize): u64 {
  const s: u64 = load<u64>(statePtr) + 0x9e3779b97f4a7c15;
  store<u64>(statePtr, s);
  let z: u64 = s;
  z = (z ^ (z >>> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >>> 27)) * 0x94d049bb133111eb;
  return z ^ (z >>> 31);
}

const DIGITS_SCRATCH: usize = memory.data(32);

export function writeAsciiUint(dst: usize, pos: i32, cap: i32, val: u32): i32 {
  let n: i32 = 0;
  let x: u32 = val;
  do {
    store<u8>(DIGITS_SCRATCH + <usize>n, <u8>(48 + (x % 10)));
    x /= 10;
    n++;
  } while (x > 0);
  if (pos + n > cap) return -1;
  for (let i: i32 = 0; i < n; i++) {
    store<u8>(dst + <usize>(pos + i), load<u8>(DIGITS_SCRATCH + <usize>(n - 1 - i)));
  }
  return pos + n;
}

export function writeAsciiI64(dst: usize, pos: i32, cap: i32, val: i64): i32 {
  let p: i32 = pos;
  let u: u64;
  if (val < 0) {
    if (p >= cap) return -1;
    store<u8>(dst + <usize>p, 45); // '-'
    p++;
    u = <u64>(-(val + 1)) + 1;
  } else {
    u = <u64>val;
  }
  let n: i32 = 0;
  do {
    store<u8>(DIGITS_SCRATCH + <usize>n, <u8>(48 + <u32>(u % 10)));
    u /= 10;
    n++;
  } while (u > 0);
  if (p + n > cap) return -1;
  for (let i: i32 = 0; i < n; i++) {
    store<u8>(dst + <usize>(p + i), load<u8>(DIGITS_SCRATCH + <usize>(n - 1 - i)));
  }
  return p + n;
}

// Writes fixed-scale decimal with 6 fractional digits (e.g., milli/micro telemetry floats)
export function writeFixedDecimal(dst: usize, pos: i32, cap: i32, val: i64): i32 {
  // Value is scaled by 1_000_000 (micros)
  let p: i32 = pos;
  let v: i64 = val;
  if (v < 0) {
    if (p >= cap) return -1;
    store<u8>(dst + <usize>p, 45);
    p++;
    v = -v;
  }
  const whole: i64 = v / 1000000;
  const frac: u32 = <u32>(v % 1000000);
  p = writeAsciiI64(dst, p, cap, whole);
  if (p < 0 || p + 7 > cap) return -1;
  store<u8>(dst + <usize>p, 46); // '.'
  p++;
  let div: u32 = 100000;
  for (let i: i32 = 0; i < 6; i++) {
    const d: u32 = (frac / div) % 10;
    store<u8>(dst + <usize>(p + i), <u8>(48 + d));
    div /= 10;
  }
  return p + 6;
}

// Parses decimal length prefix before ':' with strict leading-zero rejection.
// Returns payload length, or -1 on error. Writes colon position + 1 to outPayloadOff.
export function parseLengthPrefix(buf: usize, start: i32, end: i32, outPayloadOff: usize): i32 {
  let i: i32 = start;
  if (i >= end) return -1;
  const first: u8 = load<u8>(buf + <usize>i);
  if (first < 48 || first > 57) return -1;
  if (first == 48) {
    // Leading '0' is valid ONLY if immediately followed by ':'
    if (i + 1 >= end || load<u8>(buf + <usize>(i + 1)) != 58) return -1;
    store<i32>(outPayloadOff, i + 2);
    return 0;
  }
  let len: i32 = 0;
  let digits: i32 = 0;
  while (i < end) {
    const c: u8 = load<u8>(buf + <usize>i);
    if (c == 58) { // ':'
      if (digits == 0) return -1;
      store<i32>(outPayloadOff, i + 1);
      return len;
    }
    if (c < 48 || c > 57) return -1;
    digits++;
    if (digits > 9) return -1;
    len = len * 10 + <i32>(c - 48);
    i++;
  }
  return -1;
}

export function parseAsciiI64(buf: usize, start: i32, end: i32, outVal: usize): bool {
  if (start >= end) return false;
  let i: i32 = start;
  let neg: bool = false;
  const c0: u8 = load<u8>(buf + <usize>i);
  if (c0 == 45) {
    neg = true;
    i++;
    if (i >= end) return false;
  }
  const first: u8 = load<u8>(buf + <usize>i);
  if (first < 48 || first > 57) return false;
  if (first == 48 && i + 1 < end) return false; // no leading zeros in canonical int
  let acc: u64 = 0;
  while (i < end) {
    const c: u8 = load<u8>(buf + <usize>i);
    if (c < 48 || c > 57) return false;
    acc = acc * 10 + <u64>(c - 48);
    i++;
  }
  store<i64>(outVal, neg ? -<i64>acc : <i64>acc);
  return true;
}

export function parseFixedDecimal(buf: usize, start: i32, end: i32, outScaled: usize): bool {
  if (start >= end) return false;
  let i: i32 = start;
  let neg: bool = false;
  if (load<u8>(buf + <usize>i) == 45) {
    neg = true;
    i++;
    if (i >= end) return false;
  }
  let whole: i64 = 0;
  let frac: i64 = 0;
  let digits: i32 = 0;
  while (i < end) {
    const c: u8 = load<u8>(buf + <usize>i);
    if (c == 46) { i++; break; }
    if (c < 48 || c > 57) return false;
    whole = whole * 10 + <i64>(c - 48);
    digits++;
    i++;
  }
  if (digits == 0) return false;
  let scale: i64 = 100000;
  while (i < end) {
    const c: u8 = load<u8>(buf + <usize>i);
    if (c < 48 || c > 57) return false;
    if (scale >= 1) {
      frac += <i64>(c - 48) * scale;
      scale /= 10;
    }
    i++;
  }
  const res: i64 = whole * 1000000 + frac;
  store<i64>(outScaled, neg ? -res : res);
  return true;
}
