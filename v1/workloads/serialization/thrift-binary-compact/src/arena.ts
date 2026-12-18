// Fixed-capacity static scratch arena & wire cursor (zero imports, 100% idempotent)

const ARENA_CAP: usize = 131072;
const ARENA_BASE: usize = memory.data(131072);
let arenaOffset: usize = 0;

export function arenaReset(): void {
  arenaOffset = 0;
}

export function arenaAlloc(bytes: usize): usize {
  const aligned = (arenaOffset + 7) & ~(<usize>7);
  if (aligned + bytes > ARENA_CAP) return 0;
  arenaOffset = aligned + bytes;
  return ARENA_BASE + aligned;
}

export function arenaZero(ptr: usize, bytes: usize): void {
  for (let i: usize = 0; i < bytes; i++) {
    store<u8>(ptr + i, 0);
  }
}

export function copyMem(dst: usize, src: usize, len: usize): void {
  for (let i: usize = 0; i < len; i++) {
    store<u8>(dst + i, load<u8>(src + i));
  }
}

export function eqMem(a: usize, b: usize, len: usize): bool {
  for (let i: usize = 0; i < len; i++) {
    if (load<u8>(a + i) != load<u8>(b + i)) return false;
  }
  return true;
}

export function zigzagEncode32(n: i32): u32 {
  return <u32>((n << 1) ^ (n >> 31));
}

export function zigzagDecode32(n: u32): i32 {
  return <i32>((n >>> 1) ^ <u32>(-(<i32>(n & 1))));
}

export function zigzagEncode64(n: i64): u64 {
  return <u64>((n << 1) ^ (n >> 63));
}

export function zigzagDecode64(n: u64): i64 {
  return <i64>((n >>> 1) ^ <u64>(-(<i64>(n & 1))));
}

// WireCursor layout in static memory:
// [0..4]: bufPtr (u32)
// [4..8]: cap (u32)
// [8..12]: pos (u32)
// [12..16]: err (u32)
export const WIRE_CURSOR_SIZE: usize = 16;

export function wcInit(wc: usize, bufPtr: usize, cap: u32): void {
  store<u32>(wc + 0, <u32>bufPtr);
  store<u32>(wc + 4, cap);
  store<u32>(wc + 8, 0);
  store<u32>(wc + 12, 0);
}

@inline
export function wcPos(wc: usize): u32 {
  return load<u32>(wc + 8);
}

@inline
export function wcCap(wc: usize): u32 {
  return load<u32>(wc + 4);
}

@inline
export function wcErr(wc: usize): bool {
  return load<u32>(wc + 12) != 0;
}

@inline
export function wcSetErr(wc: usize): void {
  store<u32>(wc + 12, 1);
}

@inline
export function wcBuf(wc: usize): usize {
  return <usize>load<u32>(wc + 0);
}

@inline
export function wcWriteU8(wc: usize, v: u8): void {
  if (wcErr(wc)) return;
  const pos = wcPos(wc);
  if (pos >= wcCap(wc)) {
    wcSetErr(wc);
    return;
  }
  store<u8>(wcBuf(wc) + <usize>pos, v);
  store<u32>(wc + 8, pos + 1);
}

export function wcWriteBytes(wc: usize, src: usize, len: u32): void {
  if (wcErr(wc)) return;
  const pos = wcPos(wc);
  if (pos + len > wcCap(wc)) {
    wcSetErr(wc);
    return;
  }
  copyMem(wcBuf(wc) + <usize>pos, src, <usize>len);
  store<u32>(wc + 8, pos + len);
}

export function wcWriteI16BE(wc: usize, v: i16): void {
  const u = <u16>v;
  wcWriteU8(wc, <u8>(u >> 8));
  wcWriteU8(wc, <u8>(u & 0xff));
}

export function wcWriteI32BE(wc: usize, v: i32): void {
  const u = <u32>v;
  wcWriteU8(wc, <u8>(u >>> 24));
  wcWriteU8(wc, <u8>((u >>> 16) & 0xff));
  wcWriteU8(wc, <u8>((u >>> 8) & 0xff));
  wcWriteU8(wc, <u8>(u & 0xff));
}

export function wcWriteI64BE(wc: usize, v: i64): void {
  const u = <u64>v;
  for (let i: i32 = 7; i >= 0; i--) {
    wcWriteU8(wc, <u8>((u >>> <u64>(i * 8)) & 0xff));
  }
}

export function wcWriteF64BE(wc: usize, v: f64): void {
  wcWriteI64BE(wc, reinterpret<i64>(v));
}

export function wcWriteF64LE(wc: usize, v: f64): void {
  const u = reinterpret<u64>(v);
  for (let i: i32 = 0; i < 8; i++) {
    wcWriteU8(wc, <u8>((u >>> <u64>(i * 8)) & 0xff));
  }
}

export function wcWriteVarint32(wc: usize, n: u32): void {
  let v = n;
  while (true) {
    if ((v & ~0x7f) == 0) {
      wcWriteU8(wc, <u8>v);
      return;
    }
    wcWriteU8(wc, <u8>((v & 0x7f) | 0x80));
    v >>>= 7;
  }
}

export function wcWriteVarint64(wc: usize, n: u64): void {
  let v = n;
  while (true) {
    if ((v & ~(<u64>0x7f)) == 0) {
      wcWriteU8(wc, <u8>v);
      return;
    }
    wcWriteU8(wc, <u8>((v & 0x7f) | 0x80));
    v >>>= 7;
  }
}

@inline
export function wcReadU8(wc: usize): u8 {
  if (wcErr(wc)) return 0;
  const pos = wcPos(wc);
  if (pos >= wcCap(wc)) {
    wcSetErr(wc);
    return 0;
  }
  const b = load<u8>(wcBuf(wc) + <usize>pos);
  store<u32>(wc + 8, pos + 1);
  return b;
}

export function wcSkipBytes(wc: usize, len: u32): void {
  if (wcErr(wc)) return;
  const pos = wcPos(wc);
  if (pos + len > wcCap(wc)) {
    wcSetErr(wc);
    return;
  }
  store<u32>(wc + 8, pos + len);
}

export function wcReadBytes(wc: usize, dst: usize, len: u32): void {
  if (wcErr(wc)) return;
  const pos = wcPos(wc);
  if (pos + len > wcCap(wc)) {
    wcSetErr(wc);
    return;
  }
  copyMem(dst, wcBuf(wc) + <usize>pos, <usize>len);
  store<u32>(wc + 8, pos + len);
}

export function wcReadI16BE(wc: usize): i16 {
  const b0 = <u16>wcReadU8(wc);
  const b1 = <u16>wcReadU8(wc);
  return <i16>((b0 << 8) | b1);
}

export function wcReadI32BE(wc: usize): i32 {
  const b0 = <u32>wcReadU8(wc);
  const b1 = <u32>wcReadU8(wc);
  const b2 = <u32>wcReadU8(wc);
  const b3 = <u32>wcReadU8(wc);
  return <i32>((b0 << 24) | (b1 << 16) | (b2 << 8) | b3);
}

export function wcReadI64BE(wc: usize): i64 {
  let acc: u64 = 0;
  for (let i: i32 = 0; i < 8; i++) {
    acc = (acc << 8) | <u64>wcReadU8(wc);
  }
  return <i64>acc;
}

export function wcReadF64BE(wc: usize): f64 {
  return reinterpret<f64>(wcReadI64BE(wc));
}

export function wcReadF64LE(wc: usize): f64 {
  let acc: u64 = 0;
  for (let i: i32 = 0; i < 8; i++) {
    acc |= (<u64>wcReadU8(wc)) << <u64>(i * 8);
  }
  return reinterpret<f64>(acc);
}

export function wcReadVarint32(wc: usize): u32 {
  let res: u32 = 0;
  let shift: u32 = 0;
  for (let i: i32 = 0; i < 5; i++) {
    const b = wcReadU8(wc);
    if (wcErr(wc)) return 0;
    res |= (<u32>(b & 0x7f)) << shift;
    if ((b & 0x80) == 0) return res;
    shift += 7;
  }
  wcSetErr(wc);
  return 0;
}

export function wcReadVarint64(wc: usize): u64 {
  let res: u64 = 0;
  let shift: u64 = 0;
  for (let i: i32 = 0; i < 10; i++) {
    const b = wcReadU8(wc);
    if (wcErr(wc)) return 0;
    res |= (<u64>(b & 0x7f)) << shift;
    if ((b & 0x80) == 0) return res;
    shift += 7;
  }
  wcSetErr(wc);
  return 0;
}
