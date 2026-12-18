// Canonical Huffman code assignment, MSB-first bitstream encoder,
// 15-bit direct lookup table decoder, and canonical prefix-length table decoder.

import { MAX_BITS, NUM_SYMS } from "./package_merge";

// Encoder canonical codes (MSB-first within bit-length `len`)
export const CODE_PTR: usize = memory.data(256 * 2);      // u16[256]

// Prefix-length table decoder state (RFC 1951 / canonical base-offset style)
const BL_COUNT_PTR: usize = memory.data(16 * 2);          // u16[16]
const NEXT_CODE_PTR: usize = memory.data(16 * 2);         // u32[16] (stored as u32 for overflow safety)
const PFX_FIRST_CODE_PTR: usize = memory.data(16 * 4);    // i32[16]
const PFX_MAX_CODE_PTR: usize = memory.data(16 * 4);      // i32[16]
const PFX_OFFSET_PTR: usize = memory.data(16 * 2);        // u16[16]
const PFX_SYMS_PTR: usize = memory.data(256);             // u8[256]

// 15-bit length-limited lookup table (32768 entries x u16 = 64 KB)
// Entry format: (bit_len << 8) | symbol
export const LUT_15_SIZE: i32 = 1 << MAX_BITS; // 32768
export const LUT_15_PTR: usize = memory.data(32768 * 2);

export function buildCanonicalTables(lenPtr: usize): void {
  for (let b: i32 = 0; b <= MAX_BITS; b++) {
    store<u16>(BL_COUNT_PTR + <usize>(b << 1), 0);
    store<u32>(NEXT_CODE_PTR + <usize>(b << 2), 0);
    store<i32>(PFX_FIRST_CODE_PTR + <usize>(b << 2), 0);
    store<i32>(PFX_MAX_CODE_PTR + <usize>(b << 2), -1);
    store<u16>(PFX_OFFSET_PTR + <usize>(b << 1), 0);
  }
  for (let s: i32 = 0; s < NUM_SYMS; s++) {
    store<u16>(CODE_PTR + <usize>(s << 1), 0);
    store<u8>(PFX_SYMS_PTR + <usize>s, 0);
    let l: i32 = <i32>load<u8>(lenPtr + <usize>s);
    if (l > 0) {
      let off: usize = <usize>(l << 1);
      store<u16>(BL_COUNT_PTR + off, load<u16>(BL_COUNT_PTR + off) + 1);
    }
  }

  // Canonical code base per bit length
  let code: u32 = 0;
  let symOff: u16 = 0;
  for (let bits: i32 = 1; bits <= MAX_BITS; bits++) {
    let prevCount: u32 = <u32>load<u16>(BL_COUNT_PTR + <usize>((bits - 1) << 1));
    code = (code + prevCount) << 1;
    store<u32>(NEXT_CODE_PTR + <usize>(bits << 2), code);
    store<u16>(PFX_OFFSET_PTR + <usize>(bits << 1), symOff);
    let cnt: u16 = load<u16>(BL_COUNT_PTR + <usize>(bits << 1));
    if (cnt > 0) {
      store<i32>(PFX_FIRST_CODE_PTR + <usize>(bits << 2), <i32>code);
      store<i32>(PFX_MAX_CODE_PTR + <usize>(bits << 2), <i32>(code + <u32>cnt - 1));
    }
    symOff += cnt;
  }

  // Assign canonical codes to symbols in ascending symbol order
  for (let s: i32 = 0; s < NUM_SYMS; s++) {
    let l: i32 = <i32>load<u8>(lenPtr + <usize>s);
    if (l > 0) {
      let nOff: usize = <usize>(l << 2);
      let c: u32 = load<u32>(NEXT_CODE_PTR + nOff);
      store<u16>(CODE_PTR + <usize>(s << 1), <u16>c);
      store<u32>(NEXT_CODE_PTR + nOff, c + 1);

      let pOff: usize = <usize>(l << 1);
      let idx: i32 = <i32>load<u16>(PFX_OFFSET_PTR + pOff);
      store<u8>(PFX_SYMS_PTR + <usize>idx, <u8>s);
      store<u16>(PFX_OFFSET_PTR + pOff, <u16>(idx + 1));
    }
  }

  // Restore PFX_OFFSET_PTR to start offsets for prefix-length decoding
  symOff = 0;
  for (let bits: i32 = 1; bits <= MAX_BITS; bits++) {
    store<u16>(PFX_OFFSET_PTR + <usize>(bits << 1), symOff);
    symOff += load<u16>(BL_COUNT_PTR + <usize>(bits << 1));
  }

  // Populate 15-bit length-limited fast lookup table
  for (let i: i32 = 0; i < LUT_15_SIZE; i++) {
    store<u16>(LUT_15_PTR + <usize>(i << 1), 0);
  }
  for (let s: i32 = 0; s < NUM_SYMS; s++) {
    let l: i32 = <i32>load<u8>(lenPtr + <usize>s);
    if (l > 0) {
      let c: i32 = <i32>load<u16>(CODE_PTR + <usize>(s << 1));
      let shift: i32 = MAX_BITS - l;
      let start: i32 = c << shift;
      let span: i32 = 1 << shift;
      let entry: u16 = <u16>((l << 8) | s);
      for (let k: i32 = 0; k < span; k++) {
        store<u16>(LUT_15_PTR + <usize>((start + k) << 1), entry);
      }
    }
  }
}

// Encodes `inLen` bytes MSB-first into `outPtr`. Returns total encoded bits.
export function encodeBitstream(inPtr: usize, inLen: i32, lenPtr: usize, outPtr: usize): i32 {
  let bitBuf: u32 = 0;
  let bitCount: i32 = 0;
  let outBytes: i32 = 0;
  let totalBits: i32 = 0;

  for (let i: i32 = 0; i < inLen; i++) {
    let sym: i32 = <i32>load<u8>(inPtr + <usize>i);
    let l: i32 = <i32>load<u8>(lenPtr + <usize>sym);
    let c: u32 = <u32>load<u16>(CODE_PTR + <usize>(sym << 1));
    bitBuf = (bitBuf << l) | c;
    bitCount += l;
    totalBits += l;
    while (bitCount >= 8) {
      bitCount -= 8;
      store<u8>(outPtr + <usize>outBytes, <u8>((bitBuf >> bitCount) & 0xFF));
      outBytes++;
    }
  }
  if (bitCount > 0) {
    store<u8>(outPtr + <usize>outBytes, <u8>((bitBuf << (8 - bitCount)) & 0xFF));
  }
  return totalBits;
}

// Decodes `expectedOutLen` symbols via the 15-bit length-limited lookup table.
export function decodeWithLut15(compPtr: usize, totalBits: i32, outPtr: usize, expectedOutLen: i32): i32 {
  let compBytes: i32 = (totalBits + 7) >> 3;
  let bytePos: i32 = 0;
  let bitBuf: u32 = 0;
  let bitCount: i32 = 0;
  let outPos: i32 = 0;

  while (outPos < expectedOutLen) {
    while (bitCount < MAX_BITS && bytePos < compBytes) {
      bitBuf = (bitBuf << 8) | <u32>load<u8>(compPtr + <usize>bytePos);
      bytePos++;
      bitCount += 8;
    }
    let peek: i32;
    if (bitCount >= MAX_BITS) {
      peek = <i32>((bitBuf >> (bitCount - MAX_BITS)) & <u32>(LUT_15_SIZE - 1));
    } else {
      peek = <i32>((bitBuf << (MAX_BITS - bitCount)) & <u32>(LUT_15_SIZE - 1));
    }
    let entry: u16 = load<u16>(LUT_15_PTR + <usize>(peek << 1));
    let l: i32 = <i32>(entry >> 8);
    if (l == 0 || l > bitCount) return -1;
    store<u8>(outPtr + <usize>outPos, <u8>(entry & 0xFF));
    outPos++;
    bitCount -= l;
  }
  return outPos;
}

// Decodes `expectedOutLen` symbols directly using canonical prefix-length tables.
export function decodeWithPrefixTables(compPtr: usize, totalBits: i32, outPtr: usize, expectedOutLen: i32): i32 {
  let compBytes: i32 = (totalBits + 7) >> 3;
  let bytePos: i32 = 0;
  let curByte: u32 = 0;
  let remBits: i32 = 0;
  let outPos: i32 = 0;

  while (outPos < expectedOutLen) {
    let code: i32 = 0;
    let decoded: bool = false;
    for (let bits: i32 = 1; bits <= MAX_BITS; bits++) {
      if (remBits == 0) {
        if (bytePos >= compBytes) return -1;
        curByte = <u32>load<u8>(compPtr + <usize>bytePos);
        bytePos++;
        remBits = 8;
      }
      remBits--;
      code = (code << 1) | <i32>((curByte >> remBits) & 1);
      let maxC: i32 = load<i32>(PFX_MAX_CODE_PTR + <usize>(bits << 2));
      if (maxC >= 0 && code <= maxC) {
        let firstC: i32 = load<i32>(PFX_FIRST_CODE_PTR + <usize>(bits << 2));
        let idx: i32 = <i32>load<u16>(PFX_OFFSET_PTR + <usize>(bits << 1)) + (code - firstC);
        store<u8>(outPtr + <usize>outPos, load<u8>(PFX_SYMS_PTR + <usize>idx));
        outPos++;
        decoded = true;
        break;
      }
    }
    if (!decoded) return -2;
  }
  return outPos;
}
