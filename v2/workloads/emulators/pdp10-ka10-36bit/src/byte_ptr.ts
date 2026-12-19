// PDP-10 variable-width byte pointer manipulation (IBP, LDB, ILDB, DPB, IDPB, ADJBP)
// Byte pointer word format (36 bits, MSB=bit35 .. LSB=bit0):
//   bits 35..30 (6 bits): P = bits remaining to the right of the byte (0..36)
//   bits 29..24 (6 bits): S = byte size in bits (0..36)
//   bit  23     (1 bit) : unused (0)
//   bit  22     (1 bit) : I = indirect bit
//   bits 21..18 (4 bits): X = index accumulator
//   bits 17..0  (18 bits): Y = 18-bit address

import { MASK36 } from "./word36";

@inline
export function bpPos(bp: u64): i32 {
  return <i32>((bp >> 30) & 0x3F);
}

@inline
export function bpSize(bp: u64): i32 {
  return <i32>((bp >> 24) & 0x3F);
}

@inline
export function setBpPos(bp: u64, pos: i32): u64 {
  return (bp & 0x03FFFFFFF) | ((<u64>(pos & 0x3F)) << 30);
}

@inline
export function incrementBytePtr(bp: u64): u64 {
  const p = bpPos(bp);
  const s = bpSize(bp);
  if (p >= s) {
    return setBpPos(bp, p - s);
  }
  // Wrap to next 36-bit word: P = 36 - S, Y = (Y + 1) & 0x3FFFF
  const newP = 36 >= s ? (36 - s) : 0;
  const oldY = bp & 0x3FFFF;
  const newY = (oldY + 1) & 0x3FFFF;
  return ((bp & 0x03FFC0000) | ((<u64>(newP & 0x3F)) << 30) | newY) & MASK36;
}

@inline
export function extractByte(word: u64, pos: i32, size: i32): u64 {
  if (size <= 0 || pos >= 36) return 0;
  const effSize = pos + size > 36 ? (36 - pos) : size;
  const mask: u64 = effSize >= 36 ? MASK36 : ((<u64>1 << effSize) - 1);
  return (word >> pos) & mask;
}

@inline
export function depositByte(word: u64, byteVal: u64, pos: i32, size: i32): u64 {
  if (size <= 0 || pos >= 36) return word & MASK36;
  const effSize = pos + size > 36 ? (36 - pos) : size;
  const mask: u64 = effSize >= 36 ? MASK36 : ((<u64>1 << effSize) - 1);
  const shiftedMask = mask << pos;
  const inserted = (byteVal & mask) << pos;
  return ((word & ~shiftedMask) | inserted) & MASK36;
}
