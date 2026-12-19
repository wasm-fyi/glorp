import {
  JSON_BUF_PTR,
  STRUCT_IDX_CAP,
  loadJsonByte,
  storeStructIdx,
} from "./buffers";

// Stage 1 telemetry exported to caller
export let gStage1Count: i32 = 0;
export let gStage1Error: i32 = 0;
export let gStage1Blocks: u32 = 0;
export let gStage1Utf8SlowBlocks: u32 = 0;

export const S1_OK: i32 = 0;
export const S1_ERR_UNCLOSED_STRING: i32 = 1;
export const S1_ERR_UNESCAPED_CTRL: i32 = 2;
export const S1_ERR_INVALID_UTF8: i32 = 3;
export const S1_ERR_OVERFLOW: i32 = 4;

const EVEN_BITS: u64 = 0x5555555555555555;
const ODD_BITS: u64 = 0xAAAAAAAAAAAAAAAA;

// Validate a 64-byte block of UTF-8 when high-bit bytes are present (RFC 3629)
function validateUtf8Range(start: i32, end: i32): bool {
  let i = start;
  while (i < end) {
    const b0 = <u32>loadJsonByte(i);
    if (b0 < 0x80) {
      i++;
      continue;
    }
    if ((b0 & 0xE0) == 0xC0) {
      if (i + 1 >= end) return false;
      const b1 = <u32>loadJsonByte(i + 1);
      if ((b1 & 0xC0) != 0x80) return false;
      const cp = ((b0 & 0x1F) << 6) | (b1 & 0x3F);
      if (cp < 0x80) return false;
      i += 2;
    } else if ((b0 & 0xF0) == 0xE0) {
      if (i + 2 >= end) return false;
      const b1 = <u32>loadJsonByte(i + 1);
      const b2 = <u32>loadJsonByte(i + 2);
      if ((b1 & 0xC0) != 0x80 || (b2 & 0xC0) != 0x80) return false;
      const cp = ((b0 & 0x0F) << 12) | ((b1 & 0x3F) << 6) | (b2 & 0x3F);
      if (cp < 0x800 || (cp >= 0xD800 && cp <= 0xDFFF)) return false;
      i += 3;
    } else if ((b0 & 0xF8) == 0xF0) {
      if (i + 3 >= end) return false;
      const b1 = <u32>loadJsonByte(i + 1);
      const b2 = <u32>loadJsonByte(i + 2);
      const b3 = <u32>loadJsonByte(i + 3);
      if ((b1 & 0xC0) != 0x80 || (b2 & 0xC0) != 0x80 || (b3 & 0xC0) != 0x80) return false;
      const cp = ((b0 & 0x07) << 18) | ((b1 & 0x3F) << 12) | ((b2 & 0x3F) << 6) | (b3 & 0x3F);
      if (cp < 0x10000 || cp > 0x10FFFF) return false;
      i += 4;
    } else {
      return false;
    }
  }
  return true;
}

// Compute 64-bit prefix XOR of unescaped quotes (carry-less multiply by all-1s)
@inline
function prefixXor64(bitmask: u64): u64 {
  let m = bitmask;
  m ^= m << 1;
  m ^= m << 2;
  m ^= m << 4;
  m ^= m << 8;
  m ^= m << 16;
  m ^= m << 32;
  return m;
}

// Stage 1: simdjson-inspired 64-byte SIMD128 structural indexer.
// Uses i8x16.swizzle two-nibble LUT classification, branchless odd-backslash escape detection,
// 64-bit quote-parity prefix-XOR masking, and ctz bitmask extraction into STRUCT_IDX_PTR.
export function runStage1(len: i32): i32 {
  gStage1Count = 0;
  gStage1Error = S1_OK;
  gStage1Blocks = 0;
  gStage1Utf8SlowBlocks = 0;

  // Zero-pad 64 bytes past len for safe 64-byte SIMD block loads
  memory.fill(JSON_BUF_PTR + <usize>len, 0, 64);

  // Two-nibble classification LUTs (Langdale & Lemire, simdjson):
  //   0x01: { } [ ]
  //   0x02: ,
  //   0x04: :
  //   0x08: \t \n \r
  //   0x10: ' '
  const lowLut = i8x16(16, 0, 0, 0, 0, 0, 0, 0, 0, 8, 12, 1, 2, 9, 0, 0);
  const highLut = i8x16(8, 0, 18, 4, 0, 1, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0);
  const vMask0F = i8x16.splat(0x0F);
  const vMaskOp = i8x16.splat(0x07);
  const vMaskWs = i8x16.splat(0x18);
  const vZero = i8x16.splat(0);
  const vQuote = i8x16.splat(0x22);     // '"'
  const vBackslash = i8x16.splat(0x5C); // '\'
  const vCtrlBound = i8x16.splat(0x20); // ASCII control char bound

  let prevEscaped: u64 = 0;
  let prevInString: u64 = 0; // 0 or 0xFFFFFFFFFFFFFFFF
  let prevScalar: u64 = 0;
  let structCnt: i32 = 0;
  let hasNonAscii: bool = false;

  let blockOff: i32 = 0;
  while (blockOff < len) {
    gStage1Blocks++;
    const basePtr = JSON_BUF_PTR + <usize>blockOff;

    // Load 4 x 16-byte SIMD128 chunks (64 bytes total)
    const c0 = v128.load(basePtr);
    const c1 = v128.load(basePtr + 16);
    const c2 = v128.load(basePtr + 32);
    const c3 = v128.load(basePtr + 48);

    // Check high-bit ASCII fast-path across all 64 bytes simultaneously
    const orAll = v128.or(v128.or(c0, c1), v128.or(c2, c3));
    if (i8x16.bitmask(orAll) != 0) {
      hasNonAscii = true;
      gStage1Utf8SlowBlocks++;
    }

    // Two-nibble SIMD swizzle classification for each 16-byte lane
    const cls0 = v128.and(i8x16.swizzle(lowLut, v128.and(c0, vMask0F)), i8x16.swizzle(highLut, i8x16.shr_u(c0, 4)));
    const cls1 = v128.and(i8x16.swizzle(lowLut, v128.and(c1, vMask0F)), i8x16.swizzle(highLut, i8x16.shr_u(c1, 4)));
    const cls2 = v128.and(i8x16.swizzle(lowLut, v128.and(c2, vMask0F)), i8x16.swizzle(highLut, i8x16.shr_u(c2, 4)));
    const cls3 = v128.and(i8x16.swizzle(lowLut, v128.and(c3, vMask0F)), i8x16.swizzle(highLut, i8x16.shr_u(c3, 4)));

    // Pack 4 x 16-bit bitmasks into 64-bit bitmasks
    const op64: u64 =
      (<u64>i8x16.bitmask(i8x16.ne(v128.and(cls0, vMaskOp), vZero))) |
      ((<u64>i8x16.bitmask(i8x16.ne(v128.and(cls1, vMaskOp), vZero))) << 16) |
      ((<u64>i8x16.bitmask(i8x16.ne(v128.and(cls2, vMaskOp), vZero))) << 32) |
      ((<u64>i8x16.bitmask(i8x16.ne(v128.and(cls3, vMaskOp), vZero))) << 48);

    const ws64: u64 =
      (<u64>i8x16.bitmask(i8x16.ne(v128.and(cls0, vMaskWs), vZero))) |
      ((<u64>i8x16.bitmask(i8x16.ne(v128.and(cls1, vMaskWs), vZero))) << 16) |
      ((<u64>i8x16.bitmask(i8x16.ne(v128.and(cls2, vMaskWs), vZero))) << 32) |
      ((<u64>i8x16.bitmask(i8x16.ne(v128.and(cls3, vMaskWs), vZero))) << 48);

    const quote64: u64 =
      (<u64>i8x16.bitmask(i8x16.eq(c0, vQuote))) |
      ((<u64>i8x16.bitmask(i8x16.eq(c1, vQuote))) << 16) |
      ((<u64>i8x16.bitmask(i8x16.eq(c2, vQuote))) << 32) |
      ((<u64>i8x16.bitmask(i8x16.eq(c3, vQuote))) << 48);

    const bs64: u64 =
      (<u64>i8x16.bitmask(i8x16.eq(c0, vBackslash))) |
      ((<u64>i8x16.bitmask(i8x16.eq(c1, vBackslash))) << 16) |
      ((<u64>i8x16.bitmask(i8x16.eq(c2, vBackslash))) << 32) |
      ((<u64>i8x16.bitmask(i8x16.eq(c3, vBackslash))) << 48);

    const ctrl64: u64 =
      (<u64>i8x16.bitmask(i8x16.lt_u(c0, vCtrlBound))) |
      ((<u64>i8x16.bitmask(i8x16.lt_u(c1, vCtrlBound))) << 16) |
      ((<u64>i8x16.bitmask(i8x16.lt_u(c2, vCtrlBound))) << 32) |
      ((<u64>i8x16.bitmask(i8x16.lt_u(c3, vCtrlBound))) << 48);

    // Mask out padding bytes past len on the final partial block
    const rem = len - blockOff;
    const validMask: u64 = rem >= 64 ? ~(<u64>0) : ((<u64>1 << <u64>rem) - 1);

    // Branchless odd-backslash escape detection across 64-byte boundaries
    const followsPrev: u64 = prevEscaped;
    const bsClean: u64 = (bs64 & validMask) & ~followsPrev;
    const starts: u64 = bsClean & ~(bsClean << 1);
    const evenStarts: u64 = starts & EVEN_BITS;
    const oddStarts: u64 = starts & ODD_BITS;
    const evenCarries: u64 = bsClean + evenStarts;
    const oddCarries: u64 = bsClean + oddStarts;
    prevEscaped = oddCarries < bsClean ? 1 : 0;

    const evenEnds: u64 = evenCarries & ~bsClean;
    const oddEnds: u64 = oddCarries & ~bsClean;
    const escaped: u64 = (evenEnds & ODD_BITS) | (oddEnds & EVEN_BITS) | followsPrev;

    // Quote-parity prefix-XOR masking
    const realQuotes: u64 = (quote64 & validMask) & ~escaped;
    const inString: u64 = prefixXor64(realQuotes) ^ prevInString;
    // Arithmetic shift right by 63 propagates bit 63 parity to all 64 bits of prevInString
    prevInString = <u64>(<i64>inString >> 63);

    // RFC 8259: unescaped control characters (< 0x20) are forbidden inside strings
    // Note: inString is 1 on the opening quote and interior bytes, 0 on closing quote.
    if ((ctrl64 & validMask & inString) != 0) {
      gStage1Error = S1_ERR_UNESCAPED_CTRL;
      return S1_ERR_UNESCAPED_CTRL;
    }

    // Structural & pseudo-structural bitmask extraction:
    // - realOps: { } [ ] : , outside strings
    // - openingQuotes: realQuotes & inString (strictly opening '"' of every string)
    // - pseudoStructs: first byte of every non-string scalar (numbers, true, false, null)
    const realOps: u64 = (op64 & validMask) & ~inString;
    const openingQuotes: u64 = realQuotes & inString;
    const nonQuoteScalar: u64 = ~(op64 | ws64 | quote64) & validMask;
    const followsScalar: u64 = (nonQuoteScalar << 1) | prevScalar;
    prevScalar = nonQuoteScalar >> 63;
    const pseudoStructs: u64 = nonQuoteScalar & ~followsScalar & ~inString;

    let structMask: u64 = (realOps | openingQuotes | pseudoStructs) & validMask;

    // Branchless bit extraction via ctz<u64> + Kernighan bit clear
    while (structMask != 0) {
      const bit = <u32>ctz<u64>(structMask);
      if (structCnt >= STRUCT_IDX_CAP) {
        gStage1Error = S1_ERR_OVERFLOW;
        return S1_ERR_OVERFLOW;
      }
      storeStructIdx(structCnt, <u32>blockOff + bit);
      structCnt++;
      structMask &= structMask - 1;
    }

    blockOff += 64;
  }

  if (prevInString != 0) {
    gStage1Error = S1_ERR_UNCLOSED_STRING;
    return S1_ERR_UNCLOSED_STRING;
  }

  if (hasNonAscii) {
    if (!validateUtf8Range(0, len)) {
      gStage1Error = S1_ERR_INVALID_UTF8;
      return S1_ERR_INVALID_UTF8;
    }
  }

  gStage1Count = structCnt;
  return S1_OK;
}
