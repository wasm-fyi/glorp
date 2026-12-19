// Keiser-Lemire SIMD128 UTF-8 Validator & WHATWG U+FFFD Sanitizer in AssemblyScript.

// Error bitflags for nibble-table lookup:
// bit 0 (0x01): TOO_SHORT  (prev1 in 00..BF, curr in 80..BF)
// bit 1 (0x02): TOO_LONG   (prev1 in C0..FF, curr not in 80..BF)
// bit 2 (0x04): OVERLONG_3 (prev1 == E0, curr in 80..9F)
// bit 3 (0x08): SURROGATE  (prev1 == ED, curr in A0..BF)
// bit 4 (0x10): OVERLONG_2 (prev1 in C0..C1)
// bit 5 (0x20): OVERLONG_4 (prev1 == F0, curr in 80..8F)
// bit 6 (0x40): TOO_LARGE_F4 (prev1 == F4, curr in 90..BF)
// bit 7 (0x80): TOO_LARGE_F5 (prev1 in F5..FF)

const TBL_BYTE1_HIGH: usize = memory.data<u8>([
  0x01, 0x01, 0x01, 0x01, 0x01, 0x01, 0x01, 0x01, // 0..7 (ASCII)
  0x01, 0x01, 0x01, 0x01,                         // 8..B (continuation)
  0x12,                                           // C    (C0..C1 overlong2 + TOO_LONG)
  0x02,                                           // D    (TOO_LONG)
  0x0E,                                           // E    (TOO_LONG + OVERLONG_3 + SURROGATE)
  0xE2,                                           // F    (TOO_LONG + OVERLONG_4 + TOO_LARGE_F4 + TOO_LARGE_F5)
]);

const TBL_BYTE1_LOW: usize = memory.data<u8>([
  0x37, // 0: 0x01|0x02|0x04(E0)|0x10(C0)|0x20(F0)
  0x13, // 1: 0x01|0x02|0x10(C1)
  0x03, // 2: 0x01|0x02
  0x03, // 3: 0x01|0x02
  0x43, // 4: 0x01|0x02|0x40(F4)
  0x83, // 5: 0x01|0x02|0x80(F5)
  0x83, // 6: 0x01|0x02|0x80(F6)
  0x83, // 7: 0x01|0x02|0x80(F7)
  0x83, // 8: 0x01|0x02|0x80(F8)
  0x83, // 9: 0x01|0x02|0x80(F9)
  0x83, // A: 0x01|0x02|0x80(FA)
  0x83, // B: 0x01|0x02|0x80(FB)
  0x83, // C: 0x01|0x02|0x80(FC)
  0x8B, // D: 0x01|0x02|0x08(ED)|0x80(FD)
  0x83, // E: 0x01|0x02|0x80(FE)
  0x83, // F: 0x01|0x02|0x80(FF)
]);

const TBL_BYTE2_HIGH: usize = memory.data<u8>([
  0x92, 0x92, 0x92, 0x92, 0x92, 0x92, 0x92, 0x92, // 0..7: TOO_LONG(0x02) + OVERLONG_2(0x10) + TOO_LARGE_F5(0x80)
  0xB5,                                           // 8: TOO_SHORT(0x01) + OVERLONG_3(0x04) + OVERLONG_2(0x10) + OVERLONG_4(0x20) + TOO_LARGE_F5(0x80)
  0xD5,                                           // 9: TOO_SHORT(0x01) + OVERLONG_3(0x04) + OVERLONG_2(0x10) + TOO_LARGE_F4(0x40) + TOO_LARGE_F5(0x80)
  0xD9,                                           // A: TOO_SHORT(0x01) + SURROGATE(0x08)  + OVERLONG_2(0x10) + TOO_LARGE_F4(0x40) + TOO_LARGE_F5(0x80)
  0xD9,                                           // B: TOO_SHORT(0x01) + SURROGATE(0x08)  + OVERLONG_2(0x10) + TOO_LARGE_F4(0x40) + TOO_LARGE_F5(0x80)
  0x92, 0x92, 0x92, 0x92,                         // C..F: TOO_LONG(0x02) + OVERLONG_2(0x10) + TOO_LARGE_F5(0x80)
]);

const INCOMPLETE_MASK: usize = memory.data<u8>([
  0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
  0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
  0xEF, // lane 13 (3 bytes from end): >= 0xF0 is incomplete 4-byte
  0xDF, // lane 14 (2 bytes from end): >= 0xE0 is incomplete 3/4-byte
  0xBF, // lane 15 (1 byte from end):  >= 0xC0 is incomplete 2/3/4-byte
]);

const TAIL_SCRATCH: usize = memory.data(16);

@inline
function checkBlock(
  input: v128,
  prevInput: v128,
  t1Hi: v128,
  t1Lo: v128,
  t2Hi: v128,
  incThresh: v128
): v128 {
  // Fast ASCII check: if no MSB is set in `input`, only check if `prevInput` had an incomplete trailing sequence
  if (i8x16.bitmask(input) == 0) {
    return i8x16.sub_sat_u(prevInput, incThresh);
  }

  const prev1 = v128.shuffle<u8>(prevInput, input, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30);
  const prev2 = v128.shuffle<u8>(prevInput, input, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29);
  const prev3 = v128.shuffle<u8>(prevInput, input, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28);

  const mask0F = i8x16.splat(0x0F);
  const p1Hi = v128.and(i16x8.shr_u(prev1, 4), mask0F);
  const p1Lo = v128.and(prev1, mask0F);
  const c2Hi = v128.and(i16x8.shr_u(input, 4), mask0F);

  const b1h = i8x16.swizzle(t1Hi, p1Hi);
  const b1l = i8x16.swizzle(t1Lo, p1Lo);
  const b2h = i8x16.swizzle(t2Hi, c2Hi);

  const err2Byte = v128.and(v128.and(b1h, b1l), b2h);

  // 3-byte & 4-byte continuation tracking (Keiser-Lemire bit-0 XOR cancellation)
  const is3or4 = i8x16.sub_sat_u(prev2, i8x16.splat(<i8>0xDF));
  const is4    = i8x16.sub_sat_u(prev3, i8x16.splat(<i8>0xEF));
  const mustBeCont = i8x16.gt_u(v128.or(is3or4, is4), i8x16.splat(0));

  return v128.xor(err2Byte, v128.and(mustBeCont, i8x16.splat(1)));
}

export function validateUtf8Simd(ptr: usize, len: i32): bool {
  const t1Hi = v128.load(TBL_BYTE1_HIGH);
  const t1Lo = v128.load(TBL_BYTE1_LOW);
  const t2Hi = v128.load(TBL_BYTE2_HIGH);
  const incThresh = v128.load(INCOMPLETE_MASK);

  let prevInput = i8x16.splat(0);
  let errorAcc = i8x16.splat(0);

  let pos: i32 = 0;
  while (pos + 16 <= len) {
    const input = v128.load(ptr + <usize>pos);
    const blkErr = checkBlock(input, prevInput, t1Hi, t1Lo, t2Hi, incThresh);
    errorAcc = v128.or(errorAcc, blkErr);
    prevInput = input;
    pos += 16;
  }

  const rem = len - pos;
  if (rem > 0) {
    memory.fill(TAIL_SCRATCH, 0, 16);
    memory.copy(TAIL_SCRATCH, ptr + <usize>pos, <usize>rem);
    const tailInput = v128.load(TAIL_SCRATCH);
    const tailErr = checkBlock(tailInput, prevInput, t1Hi, t1Lo, t2Hi, incThresh);
    errorAcc = v128.or(errorAcc, tailErr);
  } else {
    // Check if the final 16-byte block ended mid-sequence
    errorAcc = v128.or(errorAcc, i8x16.sub_sat_u(prevInput, incThresh));
  }

  return !v128.any_true(errorAcc);
}

// Reference scalar RFC 3629 UTF-8 validator for differential verification
export function validateUtf8Scalar(ptr: usize, len: i32): bool {
  let i: i32 = 0;
  while (i < len) {
    const b0 = <i32>load<u8>(ptr + <usize>i);
    if (b0 <= 0x7F) {
      i++;
    } else if (b0 >= 0xC2 && b0 <= 0xDF) {
      if (i + 1 >= len) return false;
      const b1 = <i32>load<u8>(ptr + <usize>(i + 1));
      if ((b1 & 0xC0) != 0x80) return false;
      i += 2;
    } else if (b0 >= 0xE0 && b0 <= 0xEF) {
      if (i + 2 >= len) return false;
      const b1 = <i32>load<u8>(ptr + <usize>(i + 1));
      const b2 = <i32>load<u8>(ptr + <usize>(i + 2));
      if ((b1 & 0xC0) != 0x80 || (b2 & 0xC0) != 0x80) return false;
      if (b0 == 0xE0 && b1 < 0xA0) return false; // overlong
      if (b0 == 0xED && b1 > 0x9F) return false; // surrogate
      i += 3;
    } else if (b0 >= 0xF0 && b0 <= 0xF4) {
      if (i + 3 >= len) return false;
      const b1 = <i32>load<u8>(ptr + <usize>(i + 1));
      const b2 = <i32>load<u8>(ptr + <usize>(i + 2));
      const b3 = <i32>load<u8>(ptr + <usize>(i + 3));
      if ((b1 & 0xC0) != 0x80 || (b2 & 0xC0) != 0x80 || (b3 & 0xC0) != 0x80) return false;
      if (b0 == 0xF0 && b1 < 0x90) return false; // overlong
      if (b0 == 0xF4 && b1 > 0x8F) return false; // > U+10FFFF
      i += 4;
    } else {
      return false;
    }
  }
  return true;
}

// WHATWG Encoding Standard lossy UTF-8 sanitizer: replaces maximal invalid subparts with U+FFFD (EF BF BD)
export function sanitizeUtf8(srcPtr: usize, srcLen: i32, dstPtr: usize, dstCap: i32): i32 {
  if (validateUtf8Simd(srcPtr, srcLen)) {
    if (srcLen > dstCap) unreachable();
    if (srcLen > 0) memory.copy(dstPtr, srcPtr, <usize>srcLen);
    return srcLen;
  }

  let i: i32 = 0;
  let out: i32 = 0;
  while (i < srcLen) {
    const b0 = <i32>load<u8>(srcPtr + <usize>i);
    if (b0 <= 0x7F) {
      store<u8>(dstPtr + <usize>out, <u8>b0);
      out++;
      i++;
      continue;
    }
    if (b0 >= 0xC2 && b0 <= 0xDF && i + 1 < srcLen) {
      const b1 = <i32>load<u8>(srcPtr + <usize>(i + 1));
      if ((b1 & 0xC0) == 0x80) {
        store<u8>(dstPtr + <usize>out, <u8>b0);
        store<u8>(dstPtr + <usize>(out + 1), <u8>b1);
        out += 2;
        i += 2;
        continue;
      }
    } else if (b0 >= 0xE0 && b0 <= 0xEF && i + 2 < srcLen) {
      const b1 = <i32>load<u8>(srcPtr + <usize>(i + 1));
      const b2 = <i32>load<u8>(srcPtr + <usize>(i + 2));
      const ok1 = (b1 & 0xC0) == 0x80 && !(b0 == 0xE0 && b1 < 0xA0) && !(b0 == 0xED && b1 > 0x9F);
      if (ok1 && (b2 & 0xC0) == 0x80) {
        store<u8>(dstPtr + <usize>out, <u8>b0);
        store<u8>(dstPtr + <usize>(out + 1), <u8>b1);
        store<u8>(dstPtr + <usize>(out + 2), <u8>b2);
        out += 3;
        i += 3;
        continue;
      }
      // Maximal subpart length 2 if b1 was valid continuation for b0
      if (ok1) {
        store<u8>(dstPtr + <usize>out, 0xEF);
        store<u8>(dstPtr + <usize>(out + 1), 0xBF);
        store<u8>(dstPtr + <usize>(out + 2), 0xBD);
        out += 3;
        i += 2;
        continue;
      }
    } else if (b0 >= 0xF0 && b0 <= 0xF4 && i + 3 < srcLen) {
      const b1 = <i32>load<u8>(srcPtr + <usize>(i + 1));
      const b2 = <i32>load<u8>(srcPtr + <usize>(i + 2));
      const b3 = <i32>load<u8>(srcPtr + <usize>(i + 3));
      const ok1 = (b1 & 0xC0) == 0x80 && !(b0 == 0xF0 && b1 < 0x90) && !(b0 == 0xF4 && b1 > 0x8F);
      if (ok1 && (b2 & 0xC0) == 0x80) {
        if ((b3 & 0xC0) == 0x80) {
          store<u8>(dstPtr + <usize>out, <u8>b0);
          store<u8>(dstPtr + <usize>(out + 1), <u8>b1);
          store<u8>(dstPtr + <usize>(out + 2), <u8>b2);
          store<u8>(dstPtr + <usize>(out + 3), <u8>b3);
          out += 4;
          i += 4;
          continue;
        }
        // Maximal subpart length 3
        store<u8>(dstPtr + <usize>out, 0xEF);
        store<u8>(dstPtr + <usize>(out + 1), 0xBF);
        store<u8>(dstPtr + <usize>(out + 2), 0xBD);
        out += 3;
        i += 3;
        continue;
      }
      if (ok1) {
        store<u8>(dstPtr + <usize>out, 0xEF);
        store<u8>(dstPtr + <usize>(out + 1), 0xBF);
        store<u8>(dstPtr + <usize>(out + 2), 0xBD);
        out += 3;
        i += 2;
        continue;
      }
    }
    // Single invalid byte -> U+FFFD
    store<u8>(dstPtr + <usize>out, 0xEF);
    store<u8>(dstPtr + <usize>(out + 1), 0xBF);
    store<u8>(dstPtr + <usize>(out + 2), 0xBD);
    out += 3;
    i++;
  }
  return out;
}
