// Packed BCD, LLVAR/LLLVAR length prefixes, Luhn PAN validation, and Track-2 decoding.

export const DIGIT_BUF_PTR: usize = memory.data(64);

/**
 * Decodes packed BCD nibbles from `srcPtr` covering `numDigits` decimal digits
 * into ASCII digit bytes ('0'..'9') at `DIGIT_BUF_PTR` (or 'D'/'=' for Track2 separator).
 * For odd `numDigits`, handles leading zero pad in high nibble of first byte when `leftPadZero` is true,
 * or trailing 0xF pad in low nibble of last byte when `leftPadZero` is false.
 * Returns false if any decimal digit nibble is invalid (> 9 when not separator/pad).
 */
export function decodePackedBcdDigits(
  srcPtr: usize,
  numDigits: u32,
  leftPadZero: bool,
  allowTrack2Sep: bool
): bool {
  if (numDigits == 0 || numDigits > 60) return false;
  const byteCount: u32 = (numDigits + 1) >> 1;
  let outIdx: u32 = 0;

  for (let b: u32 = 0; b < byteCount; b++) {
    const byteVal: u32 = <u32>load<u8>(srcPtr + <usize>b);
    const hi: u32 = (byteVal >> 4) & 0x0f;
    const lo: u32 = byteVal & 0x0f;

    if (b == 0 && (numDigits & 1) == 1 && leftPadZero) {
      if (hi != 0) return false;
      if (!isValidNibble(lo, allowTrack2Sep)) return false;
      store<u8>(DIGIT_BUF_PTR + <usize>outIdx, <u8>(0x30 + lo));
      outIdx++;
      continue;
    }

    if (!isValidNibble(hi, allowTrack2Sep)) return false;
    store<u8>(DIGIT_BUF_PTR + <usize>outIdx, <u8>(0x30 + hi));
    outIdx++;
    if (outIdx < numDigits) {
      if (!isValidNibble(lo, allowTrack2Sep)) return false;
      store<u8>(DIGIT_BUF_PTR + <usize>outIdx, <u8>(0x30 + lo));
      outIdx++;
    } else if (!leftPadZero && lo != 0x0f && lo != 0x00) {
      return false;
    }
  }
  return outIdx == numDigits;
}

@inline
function isValidNibble(nib: u32, allowTrack2Sep: bool): bool {
  if (nib <= 9) return true;
  if (allowTrack2Sep && nib == 0x0d) return true;
  return false;
}

/**
 * Parses an unsigned decimal integer directly from packed BCD bytes.
 * Returns -1 on invalid BCD digit nibble.
 */
export function parsePackedBcdU64(srcPtr: usize, numDigits: u32): i64 {
  if (!decodePackedBcdDigits(srcPtr, numDigits, true, false)) return -1;
  let acc: i64 = 0;
  for (let i: u32 = 0; i < numDigits; i++) {
    const d: i64 = <i64>(load<u8>(DIGIT_BUF_PTR + <usize>i) - 0x30);
    if (d < 0 || d > 9) return -1;
    acc = acc * 10 + d;
  }
  return acc;
}

/**
 * Decodes 1-byte LLVAR BCD length (00..99). Returns -1 on invalid BCD nibble.
 */
@inline
export function decodeLlvarLen(ptr: usize): i32 {
  const b: u32 = <u32>load<u8>(ptr);
  const hi: u32 = (b >> 4) & 0x0f;
  const lo: u32 = b & 0x0f;
  if (hi > 9 || lo > 9) return -1;
  return <i32>(hi * 10 + lo);
}

/**
 * Decodes 2-byte LLLVAR BCD length (0000..0999). Returns -1 on invalid BCD nibble.
 */
@inline
export function decodeLllvarLen(ptr: usize): i32 {
  const b0: u32 = <u32>load<u8>(ptr);
  const b1: u32 = <u32>load<u8>(ptr + 1);
  const d0: u32 = (b0 >> 4) & 0x0f;
  const d1: u32 = b0 & 0x0f;
  const d2: u32 = (b1 >> 4) & 0x0f;
  const d3: u32 = b1 & 0x0f;
  if (d0 > 9 || d1 > 9 || d2 > 9 || d3 > 9) return -1;
  return <i32>(d0 * 1000 + d1 * 100 + d2 * 10 + d3);
}

/**
 * Luhn mod-10 checksum verification over `DIGIT_BUF_PTR[0..len)`.
 */
export function verifyLuhnDigits(len: u32): bool {
  if (len < 12 || len > 19) return false;
  let sum: u32 = 0;
  let dbl: bool = false;
  for (let i: i32 = <i32>len - 1; i >= 0; i--) {
    const ch: u32 = <u32>load<u8>(DIGIT_BUF_PTR + <usize>i);
    if (ch < 0x30 || ch > 0x39) return false;
    let d: u32 = ch - 0x30;
    if (dbl) {
      d *= 2;
      if (d > 9) d -= 9;
    }
    sum += d;
    dbl = !dbl;
  }
  return (sum % 10) == 0;
}

/**
 * Encodes a u64 decimal value into `dstPtr` as `numDigits` packed BCD digits (left zero-padded).
 */
export function encodePackedBcdU64(dstPtr: usize, numDigits: u32, val: u64): void {
  const byteCount: u32 = (numDigits + 1) >> 1;
  let v: u64 = val;
  for (let b: i32 = <i32>byteCount - 1; b >= 0; b--) {
    const lo: u8 = <u8>(v % 10);
    v /= 10;
    let hi: u8 = 0;
    if (!(b == 0 && (numDigits & 1) == 1)) {
      hi = <u8>(v % 10);
      v /= 10;
    }
    store<u8>(dstPtr + <usize>b, (hi << 4) | lo);
  }
}
