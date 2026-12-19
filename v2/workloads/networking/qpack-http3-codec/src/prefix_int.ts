@inline
export function fnv64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

@inline
export function hashBytes(ptr: usize, len: i32): u32 {
  let h: u32 = 2166136261;
  for (let i: i32 = 0; i < len; i++) {
    h = (h ^ <u32>load<u8>(ptr + <usize>i)) * 16777619;
  }
  return h == 0 ? 1 : h;
}

export function simdBytesEqual(a: usize, b: usize, len: i32): bool {
  let i: i32 = 0;
  while (i + 16 <= len) {
    const va = v128.load(a + <usize>i);
    const vb = v128.load(b + <usize>i);
    if (i8x16.bitmask(i8x16.eq(va, vb)) != 0xFFFF) {
      return false;
    }
    i += 16;
  }
  while (i < len) {
    if (load<u8>(a + <usize>i) != load<u8>(b + <usize>i)) {
      return false;
    }
    i++;
  }
  return true;
}

export function copyBytes(dst: usize, src: usize, len: i32): void {
  if (len > 0) {
    memory.copy(dst, src, <usize>len);
  }
}

// Encodes an unsigned integer with an N-bit prefix (1 <= prefixBits <= 8) per RFC 7541 / RFC 9204.
// Returns the new cursor offset in `buf`.
export function encodePrefixInt(
  buf: usize,
  off: i32,
  firstByteMask: u8,
  prefixBits: i32,
  value: u32
): i32 {
  const maxPrefix: u32 = (<u32>1 << prefixBits) - 1;
  if (value < maxPrefix) {
    store<u8>(buf + <usize>off, firstByteMask | <u8>value);
    return off + 1;
  }
  store<u8>(buf + <usize>off, firstByteMask | <u8>maxPrefix);
  let pos = off + 1;
  let rem = value - maxPrefix;
  while (rem >= 128) {
    store<u8>(buf + <usize>pos, <u8>((rem & 0x7F) | 0x80));
    pos++;
    rem >>= 7;
  }
  store<u8>(buf + <usize>pos, <u8>rem);
  return pos + 1;
}

// Result tuple packed into u64: low 32 bits = decoded value, high 32 bits = new offset (or 0xFFFFFFFF on error).
export function decodePrefixInt(buf: usize, off: i32, end: i32, prefixBits: i32): u64 {
  if (off >= end) return (<u64>0xFFFFFFFF << 32);
  const mask: u32 = (<u32>1 << prefixBits) - 1;
  let val: u32 = <u32>load<u8>(buf + <usize>off) & mask;
  let pos = off + 1;
  if (val < mask) {
    return (<u64>(<u32>pos) << 32) | <u64>val;
  }
  let m: i32 = 0;
  while (pos < end) {
    const b = <u32>load<u8>(buf + <usize>pos);
    pos++;
    val += (b & 0x7F) << m;
    if ((b & 0x80) == 0) {
      return (<u64>(<u32>pos) << 32) | <u64>val;
    }
    m += 7;
    if (m > 28) return (<u64>0xFFFFFFFF << 32);
  }
  return (<u64>0xFFFFFFFF << 32);
}
