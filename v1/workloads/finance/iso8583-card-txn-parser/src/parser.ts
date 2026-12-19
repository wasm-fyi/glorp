import {
  FMT_BITMAP,
  FMT_BCD_FIXED,
  FMT_ASCII_FIXED,
  FMT_BIN_FIXED,
  FMT_LLVAR_BCD,
  FMT_LLVAR_ASCII,
  FMT_LLLVAR_ASCII,
  FMT_LLLVAR_BIN,
  FLAG_PAN,
  FLAG_AMOUNT,
  FLAG_EMV,
  FLAG_TRACK2,
  descFormat,
  descMaxLen,
  descFlags,
  getFieldDesc,
} from "./descriptors";
import {
  DIGIT_BUF_PTR,
  decodePackedBcdDigits,
  parsePackedBcdU64,
  decodeLlvarLen,
  decodeLllvarLen,
  verifyLuhnDigits,
  encodePackedBcdU64,
} from "./bcd";
import {
  parseEmvDe55,
  resetEmvState,
  emvTagCount,
  emvHasCryptogram,
  emvCidByte,
  emvAmountAuth,
  emvTvrMask,
  emvDigest,
} from "./emv";

// Parsed field directory: 129 entries of (offset: u32, byteLen: u32) => 129 * 8 bytes
const FIELD_OFF_PTR: usize = memory.data(129 * 4);
const FIELD_LEN_PTR: usize = memory.data(129 * 4);

// Parse & switch decision state
export let parsedMti: u32 = 0;
export let bitmapLo: u64 = 0; // DE1..DE64 (MSB = DE1)
export let bitmapHi: u64 = 0; // DE65..DE128 (MSB = DE65)
export let parsedFieldCount: u32 = 0;
export let parsedAmountCents: i64 = -1;
export let parsedStan: i64 = -1;
export let parsedProcCode: i64 = -1;
export let parsedPanLuhnOk: bool = false;
export let parsedTrack2Match: bool = false;
export let parsedEmvOk: bool = false;
export let parsedErrorCode: u32 = 0; // 0 = OK

export const ERR_NONE: u32 = 0;
export const ERR_TRUNCATED: u32 = 1;
export const ERR_BAD_MTI: u32 = 2;
export const ERR_UNKNOWN_DE: u32 = 3;
export const ERR_BAD_BCD: u32 = 4;
export const ERR_BAD_LEN: u32 = 5;
export const ERR_BAD_EMV: u32 = 6;
export const ERR_TRAILING_BYTES: u32 = 7;

@inline
function clearDirectory(): void {
  parsedMti = 0;
  bitmapLo = 0;
  bitmapHi = 0;
  parsedFieldCount = 0;
  parsedAmountCents = -1;
  parsedStan = -1;
  parsedProcCode = -1;
  parsedPanLuhnOk = false;
  parsedTrack2Match = false;
  parsedEmvOk = false;
  parsedErrorCode = ERR_NONE;
  resetEmvState();
  for (let i: u32 = 0; i <= 128; i++) {
    store<u32>(FIELD_OFF_PTR + (<usize>i << 2), 0);
    store<u32>(FIELD_LEN_PTR + (<usize>i << 2), 0);
  }
}

@inline
export function isFieldPresent(de: u32): bool {
  if (de >= 1 && de <= 64) {
    return ((bitmapLo >> <u64>(64 - de)) & 1) != 0;
  }
  if (de >= 65 && de <= 128) {
    return ((bitmapHi >> <u64>(128 - de)) & 1) != 0;
  }
  return false;
}

@inline
export function getFieldOffset(de: u32): u32 {
  return load<u32>(FIELD_OFF_PTR + (<usize>de << 2));
}

@inline
export function getFieldLength(de: u32): u32 {
  return load<u32>(FIELD_LEN_PTR + (<usize>de << 2));
}

@inline
function readBeU64(ptr: usize): u64 {
  let v: u64 = 0;
  for (let i: u32 = 0; i < 8; i++) {
    v = (v << 8) | <u64>load<u8>(ptr + <usize>i);
  }
  return v;
}

@inline
function writeBeU64(ptr: usize, v: u64): void {
  for (let i: i32 = 7; i >= 0; i--) {
    store<u8>(ptr + <usize>i, <u8>(v & 0xff));
    v >>= 8;
  }
}

/**
 * Parses an ISO 8583 binary message (2-byte packed BCD MTI + 8-byte primary bitmap +
 * optional 8-byte secondary bitmap + data elements in ascending DE order).
 */
export function parseIso8583Message(msgPtr: usize, msgLen: u32): bool {
  clearDirectory();

  // Minimum: 2 bytes MTI + 8 bytes primary bitmap = 10 bytes
  if (msgLen < 10) {
    parsedErrorCode = ERR_TRUNCATED;
    return false;
  }

  const mtiVal: i64 = parsePackedBcdU64(msgPtr, 4);
  if (mtiVal < 100 || mtiVal > 999) {
    parsedErrorCode = ERR_BAD_MTI;
    return false;
  }
  parsedMti = <u32>mtiVal;

  // Validate ISO 8583 MTI version (0 = 1987, 1 = 1993) and class (1,2,4,8)
  const mtiClass: u32 = (parsedMti / 100) % 10;
  if (mtiClass != 1 && mtiClass != 2 && mtiClass != 4 && mtiClass != 8) {
    parsedErrorCode = ERR_BAD_MTI;
    return false;
  }

  let cursor: u32 = 2;
  bitmapLo = readBeU64(msgPtr + <usize>cursor);
  cursor += 8;

  const hasSecondary: bool = (bitmapLo & (<u64>1 << 63)) != 0;
  let maxDe: u32 = 64;
  if (hasSecondary) {
    if (cursor + 8 > msgLen) {
      parsedErrorCode = ERR_TRUNCATED;
      return false;
    }
    bitmapHi = readBeU64(msgPtr + <usize>cursor);
    store<u32>(FIELD_OFF_PTR + 4, cursor);
    store<u32>(FIELD_LEN_PTR + 4, 8);
    cursor += 8;
    maxDe = 128;
  }

  // Temporary PAN copy for Track2 prefix comparison (zero-allocation stack/static buffer)
  let panLen: u32 = 0;

  for (let de: u32 = 2; de <= maxDe; de++) {
    if (!isFieldPresent(de)) continue;

    const d: u32 = getFieldDesc(de);
    const fmt: u32 = descFormat(d);
    if (fmt == 0) {
      parsedErrorCode = ERR_UNKNOWN_DE;
      return false;
    }

    const maxLen: u32 = descMaxLen(d);
    const flags: u32 = descFlags(d);
    let dataOff: u32 = cursor;
    let byteLen: u32 = 0;

    if (fmt == FMT_BCD_FIXED) {
      byteLen = (maxLen + 1) >> 1;
      if (cursor + byteLen > msgLen) {
        parsedErrorCode = ERR_TRUNCATED;
        return false;
      }
      const val: i64 = parsePackedBcdU64(msgPtr + <usize>cursor, maxLen);
      if (val < 0) {
        parsedErrorCode = ERR_BAD_BCD;
        return false;
      }
      if (de == 3) parsedProcCode = val;
      if (de == 4) parsedAmountCents = val;
      if (de == 11) parsedStan = val;
      cursor += byteLen;
    } else if (fmt == FMT_ASCII_FIXED || fmt == FMT_BIN_FIXED || fmt == FMT_BITMAP) {
      byteLen = maxLen;
      if (cursor + byteLen > msgLen) {
        parsedErrorCode = ERR_TRUNCATED;
        return false;
      }
      cursor += byteLen;
    } else if (fmt == FMT_LLVAR_BCD) {
      if (cursor + 1 > msgLen) {
        parsedErrorCode = ERR_TRUNCATED;
        return false;
      }
      const digits: i32 = decodeLlvarLen(msgPtr + <usize>cursor);
      cursor += 1;
      if (digits < 0 || <u32>digits > maxLen) {
        parsedErrorCode = ERR_BAD_LEN;
        return false;
      }
      dataOff = cursor;
      byteLen = (<u32>digits + 1) >> 1;
      if (cursor + byteLen > msgLen) {
        parsedErrorCode = ERR_TRUNCATED;
        return false;
      }
      const allowSep: bool = (flags & FLAG_TRACK2) != 0;
      if (!decodePackedBcdDigits(msgPtr + <usize>cursor, <u32>digits, false, allowSep)) {
        parsedErrorCode = ERR_BAD_BCD;
        return false;
      }
      if ((flags & FLAG_PAN) != 0) {
        panLen = <u32>digits;
        parsedPanLuhnOk = verifyLuhnDigits(panLen);
      } else if (allowSep && panLen > 0) {
        // Verify Track-2 leading PAN matches DE2 up to 'D' (0x3D) separator
        let sepIdx: u32 = 0;
        while (sepIdx < <u32>digits && load<u8>(DIGIT_BUF_PTR + <usize>sepIdx) != 0x3d) {
          sepIdx++;
        }
        parsedTrack2Match = sepIdx == panLen;
      }
      cursor += byteLen;
    } else if (fmt == FMT_LLVAR_ASCII) {
      if (cursor + 1 > msgLen) {
        parsedErrorCode = ERR_TRUNCATED;
        return false;
      }
      const slen: i32 = decodeLlvarLen(msgPtr + <usize>cursor);
      cursor += 1;
      if (slen < 0 || <u32>slen > maxLen) {
        parsedErrorCode = ERR_BAD_LEN;
        return false;
      }
      dataOff = cursor;
      byteLen = <u32>slen;
      if (cursor + byteLen > msgLen) {
        parsedErrorCode = ERR_TRUNCATED;
        return false;
      }
      cursor += byteLen;
    } else if (fmt == FMT_LLLVAR_ASCII || fmt == FMT_LLLVAR_BIN) {
      if (cursor + 2 > msgLen) {
        parsedErrorCode = ERR_TRUNCATED;
        return false;
      }
      const slen: i32 = decodeLllvarLen(msgPtr + <usize>cursor);
      cursor += 2;
      if (slen < 0 || <u32>slen > maxLen) {
        parsedErrorCode = ERR_BAD_LEN;
        return false;
      }
      dataOff = cursor;
      byteLen = <u32>slen;
      if (cursor + byteLen > msgLen) {
        parsedErrorCode = ERR_TRUNCATED;
        return false;
      }
      if ((flags & FLAG_EMV) != 0) {
        parsedEmvOk = parseEmvDe55(msgPtr + <usize>dataOff, byteLen);
        if (!parsedEmvOk) {
          parsedErrorCode = ERR_BAD_EMV;
          return false;
        }
      }
      cursor += byteLen;
    }

    store<u32>(FIELD_OFF_PTR + (<usize>de << 2), dataOff);
    store<u32>(FIELD_LEN_PTR + (<usize>de << 2), byteLen);
    parsedFieldCount++;
  }

  if (cursor != msgLen) {
    parsedErrorCode = ERR_TRAILING_BYTES;
    return false;
  }

  return true;
}

/**
 * Evaluates payment-switch authorization rules on the parsed transaction and
 * builds an ISO 8583 response frame (0110/0210/0410/0810) at `respPtr`.
 * Returns the serialized response byte length.
 */
export function evaluateAndBuildResponse(reqPtr: usize, respPtr: usize, txnSeed: u32): u32 {
  // Determine response code (DE39) from parsed fields & EMV checks
  let rc0: u8 = 0x30; // '0'
  let rc1: u8 = 0x30; // '0' -> "00" Approved

  if (parsedErrorCode != ERR_NONE) {
    rc0 = 0x33; rc1 = 0x30; // "30" Format error
  } else if (parsedMti != 800) {
    if (isFieldPresent(2) && !parsedPanLuhnOk) {
      rc0 = 0x31; rc1 = 0x34; // "14" Invalid card number
    } else if (isFieldPresent(35) && isFieldPresent(2) && !parsedTrack2Match) {
      rc0 = 0x31; rc1 = 0x32; // "12" Invalid transaction
    } else if (parsedAmountCents <= 0 || parsedAmountCents > 25000000) {
      rc0 = 0x36; rc1 = 0x31; // "61" Exceeds withdrawal amount limit
    } else if (isFieldPresent(55)) {
      if (!parsedEmvOk || !emvHasCryptogram) {
        rc0 = 0x30; rc1 = 0x35; // "05" Do not honor
      } else if (emvAmountAuth >= 0 && emvAmountAuth != parsedAmountCents) {
        rc0 = 0x31; rc1 = 0x33; // "13" Amount mismatch between DE4 and EMV 9F02
      } else if ((emvCidByte & 0xc0) == 0x00) {
        // AAC (cryptogram declined by card)
        rc0 = 0x30; rc1 = 0x35;
      } else if ((emvTvrMask & 0x0080000000) != 0) {
        // TVR offline data auth failed / CVM failed
        rc0 = 0x35; rc1 = 0x31;
      }
    }
  }

  // Response MTI = request MTI + 10 (e.g. 0100->0110, 0200->0210, 0400->0410, 0800->0810)
  const respMti: u64 = <u64>(parsedMti + 10);
  encodePackedBcdU64(respPtr, 4, respMti);

  // Build response bitmap: echo DE3, DE4, DE7, DE11, DE37, DE41, DE49, DE70, DE102 if present + add DE38 & DE39
  let outLo: u64 = 0;
  let outHi: u64 = 0;
  const echoFields: u64 = 0; // handled explicitly below
  if (isFieldPresent(3)) outLo |= (<u64>1 << (64 - 3));
  if (isFieldPresent(4)) outLo |= (<u64>1 << (64 - 4));
  if (isFieldPresent(7)) outLo |= (<u64>1 << (64 - 7));
  if (isFieldPresent(11)) outLo |= (<u64>1 << (64 - 11));
  if (isFieldPresent(37)) outLo |= (<u64>1 << (64 - 37));
  if (rc0 == 0x30 && rc1 == 0x30 && parsedMti != 800) {
    outLo |= (<u64>1 << (64 - 38)); // DE38 Auth ID
  }
  outLo |= (<u64>1 << (64 - 39));   // DE39 Response Code
  if (isFieldPresent(41)) outLo |= (<u64>1 << (64 - 41));
  if (isFieldPresent(49)) outLo |= (<u64>1 << (64 - 49));
  if (isFieldPresent(70)) outHi |= (<u64>1 << (128 - 70));
  if (isFieldPresent(102)) outHi |= (<u64>1 << (128 - 102));

  let cursor: u32 = 2;
  if (outHi != 0) {
    outLo |= (<u64>1 << 63);
    writeBeU64(respPtr + <usize>cursor, outLo);
    cursor += 8;
    writeBeU64(respPtr + <usize>cursor, outHi);
    cursor += 8;
  } else {
    writeBeU64(respPtr + <usize>cursor, outLo);
    cursor += 8;
  }

  const maxDe: u32 = outHi != 0 ? 128 : 64;
  for (let de: u32 = 2; de <= maxDe; de++) {
    const present: bool = de <= 64
      ? ((outLo >> <u64>(64 - de)) & 1) != 0
      : ((outHi >> <u64>(128 - de)) & 1) != 0;
    if (!present) continue;

    if (de == 38) {
      // Deterministic 6-char auth code
      let code: u32 = (txnSeed * 1664525 + 1013904223) & 0xffffff;
      for (let k: i32 = 5; k >= 0; k--) {
        store<u8>(respPtr + <usize>(cursor + <u32>k), <u8>(0x30 + (code % 10)));
        code /= 10;
      }
      cursor += 6;
    } else if (de == 39) {
      store<u8>(respPtr + <usize>cursor, rc0);
      store<u8>(respPtr + <usize>cursor + 1, rc1);
      cursor += 2;
    } else {
      const srcOff: u32 = getFieldOffset(de);
      const srcLen: u32 = getFieldLength(de);
      const d: u32 = getFieldDesc(de);
      const fmt: u32 = descFormat(d);
      if (fmt == FMT_LLVAR_ASCII || fmt == FMT_LLVAR_BCD) {
        // Copy 1-byte length prefix too
        const total: u32 = srcLen + 1;
        for (let i: u32 = 0; i < total; i++) {
          store<u8>(respPtr + <usize>(cursor + i), load<u8>(reqPtr + <usize>(srcOff - 1 + i)));
        }
        cursor += total;
      } else {
        for (let i: u32 = 0; i < srcLen; i++) {
          store<u8>(respPtr + <usize>(cursor + i), load<u8>(reqPtr + <usize>(srcOff + i)));
        }
        cursor += srcLen;
      }
    }
  }

  return cursor;
}
