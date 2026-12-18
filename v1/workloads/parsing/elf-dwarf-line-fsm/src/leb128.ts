export const BUF_CAP: i32 = 4096;
export const dwarfBufPtr: usize = memory.data(4096);

let curPos: i32 = 0;
let curLimit: i32 = 0;
let wrPos: i32 = 0;

export function curReset(start: i32, limit: i32): void {
  curPos = start;
  curLimit = limit;
}

@inline export function curGetPos(): i32 {
  return curPos;
}

@inline export function curSetPos(p: i32): void {
  curPos = p;
}

@inline export function curSetLimit(l: i32): void {
  curLimit = l;
}

@inline export function curReadU8(): u8 {
  if (curPos >= curLimit) return 0;
  const v = load<u8>(dwarfBufPtr + <usize>curPos);
  curPos += 1;
  return v;
}

@inline export function curReadI8(): i8 {
  return <i8>curReadU8();
}

export function curReadU16(): u16 {
  const b0 = <u16>curReadU8();
  const b1 = <u16>curReadU8();
  return b0 | (b1 << 8);
}

export function curReadU32(): u32 {
  const b0 = <u32>curReadU8();
  const b1 = <u32>curReadU8();
  const b2 = <u32>curReadU8();
  const b3 = <u32>curReadU8();
  return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24);
}

export function curReadU64(): u64 {
  const lo = <u64>curReadU32();
  const hi = <u64>curReadU32();
  return lo | (hi << 32);
}

export function curReadULEB128(): u32 {
  let result: u32 = 0;
  let shift: u32 = 0;
  while (curPos < curLimit) {
    const byte = curReadU8();
    result |= <u32>(byte & 0x7F) << shift;
    if ((byte & 0x80) == 0) break;
    shift += 7;
  }
  return result;
}

export function curReadSLEB128(): i32 {
  let result: i32 = 0;
  let shift: u32 = 0;
  let byte: u8 = 0;
  while (curPos < curLimit) {
    byte = curReadU8();
    result |= <i32>(byte & 0x7F) << shift;
    shift += 7;
    if ((byte & 0x80) == 0) break;
  }
  if (shift < 32 && (byte & 0x40) != 0) {
    result |= (<i32>-1) << shift;
  }
  return result;
}

export function curSkipCString(): u32 {
  let h: u32 = 2166136261;
  while (curPos < curLimit) {
    const b = curReadU8();
    if (b == 0) break;
    h = (h ^ <u32>b) * 16777619;
  }
  return h;
}

export function wrReset(): void {
  wrPos = 0;
}

@inline export function wrGetPos(): i32 {
  return wrPos;
}

export function wrWriteU8(v: u8): void {
  store<u8>(dwarfBufPtr + <usize>wrPos, v);
  wrPos += 1;
}

export function wrWriteU16(v: u16): void {
  wrWriteU8(<u8>(v & 0xFF));
  wrWriteU8(<u8>((v >> 8) & 0xFF));
}

export function wrWriteU32(v: u32): void {
  wrWriteU8(<u8>(v & 0xFF));
  wrWriteU8(<u8>((v >> 8) & 0xFF));
  wrWriteU8(<u8>((v >> 16) & 0xFF));
  wrWriteU8(<u8>((v >> 24) & 0xFF));
}

export function wrWriteU64(v: u64): void {
  wrWriteU32(<u32>(v & 0xFFFFFFFF));
  wrWriteU32(<u32>((v >> 32) & 0xFFFFFFFF));
}

export function wrWriteULEB128(v0: u32): void {
  let v = v0;
  do {
    let byte: u8 = <u8>(v & 0x7F);
    v >>= 7;
    if (v != 0) byte |= 0x80;
    wrWriteU8(byte);
  } while (v != 0);
}

export function wrWriteSLEB128(v0: i32): void {
  let v = v0;
  let more = true;
  while (more) {
    let byte: u8 = <u8>(v & 0x7F);
    v >>= 7;
    const signBit = (byte & 0x40) != 0;
    if ((v == 0 && !signBit) || (v == -1 && signBit)) {
      more = false;
    } else {
      byte |= 0x80;
    }
    wrWriteU8(byte);
  }
}

export function wrWriteCString(s: string): void {
  for (let i: i32 = 0; i < s.length; i++) {
    wrWriteU8(<u8>s.charCodeAt(i));
  }
  wrWriteU8(0);
}

export function wrPatchU8(offset: i32, v: u8): void {
  store<u8>(dwarfBufPtr + <usize>offset, v);
}

export function wrPatchU32(offset: i32, v: u32): void {
  store<u8>(dwarfBufPtr + <usize>offset, <u8>(v & 0xFF));
  store<u8>(dwarfBufPtr + <usize>(offset + 1), <u8>((v >> 8) & 0xFF));
  store<u8>(dwarfBufPtr + <usize>(offset + 2), <u8>((v >> 16) & 0xFF));
  store<u8>(dwarfBufPtr + <usize>(offset + 3), <u8>((v >> 24) & 0xFF));
}
