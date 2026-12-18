// SQLite4 1-9 byte order-preserving unsigned varint codec.

export function putVarint64(dst: usize, v: u64): i32 {
  if (v <= 240) {
    store<u8>(dst, <u8>v);
    return 1;
  }
  if (v <= 2287) {
    const x: u64 = v - 241;
    store<u8>(dst, <u8>(241 + (x >> 8)));
    store<u8>(dst + 1, <u8>(x & 0xff));
    return 2;
  }
  if (v <= 67823) {
    const x: u64 = v - 2288;
    store<u8>(dst, 249);
    store<u8>(dst + 1, <u8>(x >> 8));
    store<u8>(dst + 2, <u8>(x & 0xff));
    return 3;
  }
  if (v <= 0xffffff) {
    store<u8>(dst, 250);
    store<u8>(dst + 1, <u8>((v >> 16) & 0xff));
    store<u8>(dst + 2, <u8>((v >> 8) & 0xff));
    store<u8>(dst + 3, <u8>(v & 0xff));
    return 4;
  }
  if (v <= 0xffffffff) {
    store<u8>(dst, 251);
    store<u8>(dst + 1, <u8>((v >> 24) & 0xff));
    store<u8>(dst + 2, <u8>((v >> 16) & 0xff));
    store<u8>(dst + 3, <u8>((v >> 8) & 0xff));
    store<u8>(dst + 4, <u8>(v & 0xff));
    return 5;
  }
  if (v <= 0xffffffffff) {
    store<u8>(dst, 252);
    store<u8>(dst + 1, <u8>((v >> 32) & 0xff));
    store<u8>(dst + 2, <u8>((v >> 24) & 0xff));
    store<u8>(dst + 3, <u8>((v >> 16) & 0xff));
    store<u8>(dst + 4, <u8>((v >> 8) & 0xff));
    store<u8>(dst + 5, <u8>(v & 0xff));
    return 6;
  }
  if (v <= 0xffffffffffff) {
    store<u8>(dst, 253);
    store<u8>(dst + 1, <u8>((v >> 40) & 0xff));
    store<u8>(dst + 2, <u8>((v >> 32) & 0xff));
    store<u8>(dst + 3, <u8>((v >> 24) & 0xff));
    store<u8>(dst + 4, <u8>((v >> 16) & 0xff));
    store<u8>(dst + 5, <u8>((v >> 8) & 0xff));
    store<u8>(dst + 6, <u8>(v & 0xff));
    return 7;
  }
  if (v <= 0xffffffffffffff) {
    store<u8>(dst, 254);
    store<u8>(dst + 1, <u8>((v >> 48) & 0xff));
    store<u8>(dst + 2, <u8>((v >> 40) & 0xff));
    store<u8>(dst + 3, <u8>((v >> 32) & 0xff));
    store<u8>(dst + 4, <u8>((v >> 24) & 0xff));
    store<u8>(dst + 5, <u8>((v >> 16) & 0xff));
    store<u8>(dst + 6, <u8>((v >> 8) & 0xff));
    store<u8>(dst + 7, <u8>(v & 0xff));
    return 8;
  }
  store<u8>(dst, 255);
  store<u8>(dst + 1, <u8>((v >> 56) & 0xff));
  store<u8>(dst + 2, <u8>((v >> 48) & 0xff));
  store<u8>(dst + 3, <u8>((v >> 40) & 0xff));
  store<u8>(dst + 4, <u8>((v >> 32) & 0xff));
  store<u8>(dst + 5, <u8>((v >> 24) & 0xff));
  store<u8>(dst + 6, <u8>((v >> 16) & 0xff));
  store<u8>(dst + 7, <u8>((v >> 8) & 0xff));
  store<u8>(dst + 8, <u8>(v & 0xff));
  return 9;
}

export function getVarintLen(b0: u8): i32 {
  if (b0 <= 240) return 1;
  if (b0 <= 248) return 2;
  if (b0 == 249) return 3;
  return <i32>b0 - 246; // 250->4, 251->5, 252->6, 253->7, 254->8, 255->9
}

export function getVarint64(src: usize): u64 {
  const b0: u64 = <u64>load<u8>(src);
  if (b0 <= 240) return b0;
  if (b0 <= 248) {
    return 241 + ((b0 - 241) << 8) + <u64>load<u8>(src + 1);
  }
  if (b0 == 249) {
    return 2288 + (<u64>load<u8>(src + 1) << 8) + <u64>load<u8>(src + 2);
  }
  const nBytes: i32 = <i32>b0 - 247; // 3..8 payload bytes
  let acc: u64 = 0;
  for (let i: i32 = 1; i <= nBytes; i++) {
    acc = (acc << 8) | <u64>load<u8>(src + <usize>i);
  }
  return acc;
}

// IEEE-754 f64 -> order-preserving u64 (negative flips all bits; non-negative flips sign bit)
export function floatToSortableU64(v: f64): u64 {
  const bits: u64 = reinterpret<u64>(v);
  if ((bits & 0x8000000000000000) != 0) {
    return ~bits;
  }
  return bits | 0x8000000000000000;
}

export function sortableU64ToFloat(u: u64): f64 {
  const bits: u64 = (u & 0x8000000000000000) != 0 ? (u & 0x7fffffffffffffff) : ~u;
  return reinterpret<f64>(bits);
}
