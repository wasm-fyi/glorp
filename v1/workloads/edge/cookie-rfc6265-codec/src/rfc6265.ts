// RFC 6265bis Cookie and Set-Cookie bitflags and parser.

export const FLAG_SECURE: u32           = 1 << 0;
export const FLAG_HTTPONLY: u32         = 1 << 1;
export const FLAG_HOST_ONLY: u32        = 1 << 2;
export const FLAG_PARTITIONED: u32      = 1 << 3;
export const FLAG_HAS_MAX_AGE: u32      = 1 << 4;
export const FLAG_HAS_EXPIRES: u32      = 1 << 5;
export const FLAG_EXPIRE_IMMEDIATE: u32 = 1 << 6;
export const FLAG_HAS_DOMAIN: u32       = 1 << 7;
export const FLAG_HAS_PATH: u32         = 1 << 8;
export const FLAG_PREFIX_SECURE: u32    = 1 << 9;
export const FLAG_PREFIX_HOST: u32      = 1 << 10;
export const FLAG_SAMESITE_LAX: u32     = 1 << 11;
export const FLAG_SAMESITE_STRICT: u32  = 1 << 12;
export const FLAG_SAMESITE_NONE: u32    = 1 << 13;
export const FLAG_VALID: u32            = 1 << 14;

export const ERR_NONE: u32              = 0;
export const ERR_SYNTAX: u32            = 1;
export const ERR_CTL_OR_EMPTY: u32      = 2;
export const ERR_INSECURE_ORIGIN: u32   = 3;
export const ERR_PREFIX_SECURE: u32     = 4;
export const ERR_PREFIX_HOST: u32       = 5;
export const ERR_SAMESITE_NONE: u32     = 6;
export const ERR_PARTITIONED: u32       = 7;
export const ERR_DOMAIN_MISMATCH: u32   = 8;

// Layout of a CookieSlice in memory (12 bytes):
//   0: nameOff (u16)
//   2: nameLen (u16)
//   4: valOff  (u16)
//   6: valLen  (u16)
//   8: valid   (u8)
//   9: quoted  (u8)
//  10: pad     (u16)
export const SLICE_STRIDE: usize = 12;

// Layout of SetCookieResult in memory (40 bytes):
//   0: flags      (u32)
//   4: errorCode  (u32)
//   8: expirySec  (i64)
//  16: nameOff    (u16)
//  18: nameLen    (u16)
//  20: valOff     (u16)
//  22: valLen     (u16)
//  24: domainOff  (u16)
//  26: domainLen  (u16)
//  28: pathOff    (u16)
//  30: pathLen    (u16)
//  32: effSameSite(u8) // 0=unset/default(Lax), 1=Lax, 2=Strict, 3=None
//  33: persistent (u8)
//  34: pad        (u16)
export const RESULT_SIZE: usize = 40;

const LIT_GMT: usize         = memory.data<u8>([0x47, 0x4d, 0x54]); // "GMT"
const LIT_HOST_PFX: usize    = memory.data<u8>([0x5f, 0x5f, 0x48, 0x6f, 0x73, 0x74, 0x2d]); // "__Host-"
const LIT_SECURE_PFX: usize  = memory.data<u8>([0x5f, 0x5f, 0x53, 0x65, 0x63, 0x75, 0x72, 0x65, 0x2d]); // "__Secure-"
const LIT_SECURE: usize      = memory.data<u8>([0x73, 0x65, 0x63, 0x75, 0x72, 0x65]); // "secure"
const LIT_HTTPONLY: usize    = memory.data<u8>([0x68, 0x74, 0x74, 0x70, 0x6f, 0x6e, 0x6c, 0x79]); // "httponly"
const LIT_PARTITIONED: usize = memory.data<u8>([0x70, 0x61, 0x72, 0x74, 0x69, 0x74, 0x69, 0x6f, 0x6e, 0x65, 0x64]); // "partitioned"
const LIT_MAX_AGE: usize     = memory.data<u8>([0x6d, 0x61, 0x78, 0x2d, 0x61, 0x67, 0x65]); // "max-age"
const LIT_EXPIRES: usize     = memory.data<u8>([0x65, 0x78, 0x70, 0x69, 0x72, 0x65, 0x73]); // "expires"
const LIT_DOMAIN: usize      = memory.data<u8>([0x64, 0x6f, 0x6d, 0x61, 0x69, 0x6e]); // "domain"
const LIT_PATH: usize        = memory.data<u8>([0x70, 0x61, 0x74, 0x68]); // "path"
const LIT_SAMESITE: usize    = memory.data<u8>([0x73, 0x61, 0x6d, 0x65, 0x73, 0x69, 0x74, 0x65]); // "samesite"
const LIT_STRICT: usize      = memory.data<u8>([0x73, 0x74, 0x72, 0x69, 0x63, 0x74]); // "strict"
const LIT_LAX: usize         = memory.data<u8>([0x6c, 0x61, 0x78]); // "lax"
const LIT_NONE: usize        = memory.data<u8>([0x6e, 0x6f, 0x6e, 0x65]); // "none"

@inline
function toLowerAscii(c: u8): u8 {
  return (c >= 0x41 && c <= 0x5a) ? <u8>(c + 32) : c;
}

@inline
function isOws(c: u8): bool {
  return c == 0x20 || c == 0x09;
}

@inline
function isDigit(c: u8): bool {
  return c >= 0x30 && c <= 0x39;
}

function isTokenChar(c: u8): bool {
  if (c >= 0x30 && c <= 0x39) return true;
  if (c >= 0x41 && c <= 0x5a) return true;
  if (c >= 0x61 && c <= 0x7a) return true;
  switch (c) {
    case 0x21: case 0x23: case 0x24: case 0x25: case 0x26:
    case 0x27: case 0x2a: case 0x2b: case 0x2d: case 0x2e:
    case 0x5e: case 0x5f: case 0x60: case 0x7c: case 0x7e:
      return true;
    default:
      return false;
  }
}

@inline
function isCookieOctet(c: u8): bool {
  return c == 0x21 ||
    (c >= 0x23 && c <= 0x2b) ||
    (c >= 0x2d && c <= 0x3a) ||
    (c >= 0x3c && c <= 0x5b) ||
    (c >= 0x5d && c <= 0x7e);
}

function validateToken(ptr: usize, off: i32, len: i32): bool {
  if (len <= 0) return false;
  for (let i: i32 = 0; i < len; i++) {
    if (!isTokenChar(load<u8>(ptr + <usize>(off + i)))) return false;
  }
  return true;
}

function validateCookieValue(ptr: usize, off: i32, len: i32): i32 {
  if (len >= 2 && load<u8>(ptr + <usize>off) == 0x22 && load<u8>(ptr + <usize>(off + len - 1)) == 0x22) {
    for (let i: i32 = 1; i < len - 1; i++) {
      if (!isCookieOctet(load<u8>(ptr + <usize>(off + i)))) return 0;
    }
    return 2;
  }
  for (let i: i32 = 0; i < len; i++) {
    if (!isCookieOctet(load<u8>(ptr + <usize>(off + i)))) return 0;
  }
  return 1;
}

function hasControlChar(ptr: usize, off: i32, len: i32): bool {
  for (let i: i32 = 0; i < len; i++) {
    const c = load<u8>(ptr + <usize>(off + i));
    if (c <= 0x1f || c == 0x7f) return true;
  }
  return false;
}

function trimOwsRange(ptr: usize, start: i32, end: i32): i64 {
  let s = start;
  let e = end;
  while (s < e && isOws(load<u8>(ptr + <usize>s))) s++;
  while (e > s && isOws(load<u8>(ptr + <usize>(e - 1)))) e--;
  return (<i64>s << 32) | <i64>(<u32>e);
}

function eqIgnoreCaseLit(ptr: usize, off: i32, len: i32, litPtr: usize, litLen: i32): bool {
  if (len != litLen) return false;
  for (let i: i32 = 0; i < len; i++) {
    const a = toLowerAscii(load<u8>(ptr + <usize>(off + i)));
    const b = toLowerAscii(load<u8>(litPtr + <usize>i));
    if (a != b) return false;
  }
  return true;
}

function startsWithExactLit(ptr: usize, off: i32, len: i32, litPtr: usize, litLen: i32): bool {
  if (len < litLen) return false;
  for (let i: i32 = 0; i < litLen; i++) {
    if (load<u8>(ptr + <usize>(off + i)) != load<u8>(litPtr + <usize>i)) return false;
  }
  return true;
}

function startsWithIgnoreCaseLit(ptr: usize, off: i32, len: i32, litPtr: usize, litLen: i32): bool {
  if (len < litLen) return false;
  for (let i: i32 = 0; i < litLen; i++) {
    const a = toLowerAscii(load<u8>(ptr + <usize>(off + i)));
    const b = toLowerAscii(load<u8>(litPtr + <usize>i));
    if (a != b) return false;
  }
  return true;
}

function parseInt2(ptr: usize, off: i32): i32 {
  const a = load<u8>(ptr + <usize>off);
  const b = load<u8>(ptr + <usize>(off + 1));
  if (!isDigit(a) || !isDigit(b)) return -1;
  return <i32>(a - 0x30) * 10 + <i32>(b - 0x30);
}

function parseInt4(ptr: usize, off: i32): i32 {
  let acc: i32 = 0;
  for (let i: i32 = 0; i < 4; i++) {
    const c = load<u8>(ptr + <usize>(off + i));
    if (!isDigit(c)) return -1;
    acc = acc * 10 + <i32>(c - 0x30);
  }
  return acc;
}

function parseMonth3(ptr: usize, off: i32): i32 {
  const c0 = toLowerAscii(load<u8>(ptr + <usize>off));
  const c1 = toLowerAscii(load<u8>(ptr + <usize>(off + 1)));
  const c2 = toLowerAscii(load<u8>(ptr + <usize>(off + 2)));
  const tag: u32 = (<u32>c0 << 16) | (<u32>c1 << 8) | <u32>c2;
  switch (tag) {
    case 0x6a616e: return 1;
    case 0x666562: return 2;
    case 0x6d6172: return 3;
    case 0x617072: return 4;
    case 0x6d6179: return 5;
    case 0x6a756e: return 6;
    case 0x6a756c: return 7;
    case 0x617567: return 8;
    case 0x736570: return 9;
    case 0x6f6374: return 10;
    case 0x6e6f76: return 11;
    case 0x646563: return 12;
    default: return -1;
  }
}

function isLeapYear(y: i32): bool {
  return (y % 4 == 0 && y % 100 != 0) || (y % 400 == 0);
}

function daysInMonth(y: i32, m: i32): i32 {
  switch (m) {
    case 1: case 3: case 5: case 7: case 8: case 10: case 12: return 31;
    case 4: case 6: case 9: case 11: return 30;
    case 2: return isLeapYear(y) ? 29 : 28;
    default: return 0;
  }
}

function civilToEpochSeconds(year: i32, month: i32, day: i32, hh: i32, mm: i32, ss: i32): i64 {
  let y: i64 = <i64>year - (month <= 2 ? 1 : 0);
  const era: i64 = (y >= 0 ? y : y - 399) / 400;
  const yoe: i64 = y - era * 400;
  const mAdj: i64 = <i64>month + (month > 2 ? -3 : 9);
  const doy: i64 = (153 * mAdj + 2) / 5 + <i64>day - 1;
  const doe: i64 = yoe * 365 + yoe / 4 - yoe / 100 + doy;
  const days: i64 = era * 146097 + doe - 719468;
  return days * 86400 + <i64>hh * 3600 + <i64>mm * 60 + <i64>ss;
}

export function parseImfFixdate(ptr: usize, off: i32, len: i32): i64 {
  if (len != 29) return -1;
  if (load<u8>(ptr + <usize>(off + 3)) != 0x2c || load<u8>(ptr + <usize>(off + 4)) != 0x20) return -1;
  if (load<u8>(ptr + <usize>(off + 7)) != 0x20 || load<u8>(ptr + <usize>(off + 11)) != 0x20) return -1;
  if (load<u8>(ptr + <usize>(off + 16)) != 0x20 || load<u8>(ptr + <usize>(off + 25)) != 0x20) return -1;
  if (load<u8>(ptr + <usize>(off + 19)) != 0x3a || load<u8>(ptr + <usize>(off + 22)) != 0x3a) return -1;
  if (!eqIgnoreCaseLit(ptr, off + 26, 3, LIT_GMT, 3)) return -1;

  const day = parseInt2(ptr, off + 5);
  const month = parseMonth3(ptr, off + 8);
  const year = parseInt4(ptr, off + 12);
  const hh = parseInt2(ptr, off + 17);
  const mm = parseInt2(ptr, off + 20);
  const ss = parseInt2(ptr, off + 23);

  if (year < 1601 || month < 1 || day < 1 || day > daysInMonth(year, month)) return -1;
  if (hh < 0 || hh > 23 || mm < 0 || mm > 59 || ss < 0 || ss > 59) return -1;

  return civilToEpochSeconds(year, month, day, hh, mm, ss);
}

function parseMaxAge(ptr: usize, off: i32, len: i32): i64 {
  if (len <= 0) return i64.MIN_VALUE;
  let i: i32 = 0;
  let neg: bool = false;
  const first = load<u8>(ptr + <usize>off);
  if (first == 0x2d) {
    neg = true;
    i = 1;
    if (len == 1) return i64.MIN_VALUE;
  }
  let acc: i64 = 0;
  for (; i < len; i++) {
    const c = load<u8>(ptr + <usize>(off + i));
    if (!isDigit(c)) return i64.MIN_VALUE;
    if (acc < 1000000000000) {
      acc = acc * 10 + <i64>(c - 0x30);
    }
  }
  return neg ? -acc : acc;
}

export function domainMatches(
  reqPtr: usize, reqOff: i32, reqLen: i32,
  domPtr: usize, domOff: i32, domLen: i32
): bool {
  if (reqLen <= 0 || domLen <= 0) return false;
  let dOff = domOff;
  let dLen = domLen;
  if (load<u8>(domPtr + <usize>dOff) == 0x2e) {
    dOff++;
    dLen--;
  }
  if (dLen <= 0 || dLen > reqLen) return false;

  const diff = reqLen - dLen;
  for (let i: i32 = 0; i < dLen; i++) {
    const rc = toLowerAscii(load<u8>(reqPtr + <usize>(reqOff + diff + i)));
    const dc = toLowerAscii(load<u8>(domPtr + <usize>(dOff + i)));
    if (rc != dc) return false;
  }
  if (diff == 0) return true;
  if (load<u8>(reqPtr + <usize>(reqOff + diff - 1)) != 0x2e) return false;
  const lastChar = load<u8>(reqPtr + <usize>(reqOff + reqLen - 1));
  if (isDigit(lastChar)) return false;
  return true;
}

export function parseCookieHeader(
  bufPtr: usize, len: i32,
  outSlicesPtr: usize, maxSlices: i32
): i32 {
  if (len <= 0) return 0;
  if (hasControlChar(bufPtr, 0, len)) return -1;

  let count: i32 = 0;
  let pos: i32 = 0;
  while (pos < len) {
    let semi = pos;
    while (semi < len && load<u8>(bufPtr + <usize>semi) != 0x3b) semi++;

    const trimmed = trimOwsRange(bufPtr, pos, semi);
    const pStart: i32 = <i32>(trimmed >> 32);
    const pEnd: i32 = <i32>(trimmed & 0xffffffff);

    if (pStart < pEnd) {
      let eq: i32 = -1;
      for (let i = pStart; i < pEnd; i++) {
        if (load<u8>(bufPtr + <usize>i) == 0x3d) {
          eq = i;
          break;
        }
      }
      if (eq < 0) return -2;

      const nameTrim = trimOwsRange(bufPtr, pStart, eq);
      const nStart: i32 = <i32>(nameTrim >> 32);
      const nLen: i32 = <i32>(nameTrim & 0xffffffff) - nStart;

      const valTrim = trimOwsRange(bufPtr, eq + 1, pEnd);
      const vStart: i32 = <i32>(valTrim >> 32);
      const vLen: i32 = <i32>(valTrim & 0xffffffff) - vStart;

      if (!validateToken(bufPtr, nStart, nLen)) return -3;
      const valKind = validateCookieValue(bufPtr, vStart, vLen);
      if (valKind == 0) return -4;

      if (count < maxSlices) {
        const slot = outSlicesPtr + <usize>count * SLICE_STRIDE;
        store<u16>(slot + 0, <u16>nStart);
        store<u16>(slot + 2, <u16>nLen);
        if (valKind == 2) {
          store<u16>(slot + 4, <u16>(vStart + 1));
          store<u16>(slot + 6, <u16>(vLen - 2));
        } else {
          store<u16>(slot + 4, <u16>vStart);
          store<u16>(slot + 6, <u16>vLen);
        }
        store<u8>(slot + 8, 1);
        store<u8>(slot + 9, valKind == 2 ? 1 : 0);
        store<u16>(slot + 10, 0);
      }
      count++;
    }
    pos = semi + 1;
  }
  return count;
}

export function parseSetCookieHeader(
  bufPtr: usize, len: i32,
  isHttps: bool,
  reqHostPtr: usize, reqHostLen: i32,
  nowSec: i64,
  resPtr: usize
): u32 {
  for (let i: usize = 0; i < RESULT_SIZE; i += 4) {
    store<u32>(resPtr + i, 0);
  }

  if (len <= 0 || hasControlChar(bufPtr, 0, len)) {
    store<u32>(resPtr + 4, ERR_CTL_OR_EMPTY);
    return ERR_CTL_OR_EMPTY;
  }

  let firstSemi: i32 = 0;
  while (firstSemi < len && load<u8>(bufPtr + <usize>firstSemi) != 0x3b) firstSemi++;

  let eq: i32 = -1;
  for (let i: i32 = 0; i < firstSemi; i++) {
    if (load<u8>(bufPtr + <usize>i) == 0x3d) {
      eq = i;
      break;
    }
  }
  if (eq <= 0) {
    store<u32>(resPtr + 4, ERR_SYNTAX);
    return ERR_SYNTAX;
  }

  const nameTrim = trimOwsRange(bufPtr, 0, eq);
  const nStart: i32 = <i32>(nameTrim >> 32);
  const nLen: i32 = <i32>(nameTrim & 0xffffffff) - nStart;

  const valTrim = trimOwsRange(bufPtr, eq + 1, firstSemi);
  const vStart: i32 = <i32>(valTrim >> 32);
  const vLen: i32 = <i32>(valTrim & 0xffffffff) - vStart;

  if (!validateToken(bufPtr, nStart, nLen)) {
    store<u32>(resPtr + 4, ERR_SYNTAX);
    return ERR_SYNTAX;
  }
  const valKind = validateCookieValue(bufPtr, vStart, vLen);
  if (valKind == 0) {
    store<u32>(resPtr + 4, ERR_SYNTAX);
    return ERR_SYNTAX;
  }

  let flags: u32 = FLAG_HOST_ONLY;
  if (startsWithExactLit(bufPtr, nStart, nLen, LIT_HOST_PFX, 7)) {
    flags |= FLAG_PREFIX_HOST;
  } else if (startsWithExactLit(bufPtr, nStart, nLen, LIT_SECURE_PFX, 9)) {
    flags |= FLAG_PREFIX_SECURE;
  } else if (startsWithIgnoreCaseLit(bufPtr, nStart, nLen, LIT_HOST_PFX, 7)) {
    flags |= FLAG_PREFIX_HOST;
  } else if (startsWithIgnoreCaseLit(bufPtr, nStart, nLen, LIT_SECURE_PFX, 9)) {
    flags |= FLAG_PREFIX_SECURE;
  }

  let maxAgeSec: i64 = i64.MIN_VALUE;
  let expiresSec: i64 = -1;
  let domOff: i32 = 0;
  let domLen: i32 = 0;
  let pathOff: i32 = 0;
  let pathLen: i32 = 0;
  let effSameSite: u8 = 0;

  let pos: i32 = firstSemi + 1;
  while (pos < len) {
    let semi = pos;
    while (semi < len && load<u8>(bufPtr + <usize>semi) != 0x3b) semi++;

    const attrTrim = trimOwsRange(bufPtr, pos, semi);
    const aStart: i32 = <i32>(attrTrim >> 32);
    const aEnd: i32 = <i32>(attrTrim & 0xffffffff);

    if (aStart < aEnd) {
      let aEq: i32 = -1;
      for (let i = aStart; i < aEnd; i++) {
        if (load<u8>(bufPtr + <usize>i) == 0x3d) {
          aEq = i;
          break;
        }
      }
      const kEnd = aEq >= 0 ? aEq : aEnd;
      const kTrim = trimOwsRange(bufPtr, aStart, kEnd);
      const kStart: i32 = <i32>(kTrim >> 32);
      const kLen: i32 = <i32>(kTrim & 0xffffffff) - kStart;

      let vOff: i32 = 0;
      let avLen: i32 = 0;
      if (aEq >= 0) {
        const avTrim = trimOwsRange(bufPtr, aEq + 1, aEnd);
        vOff = <i32>(avTrim >> 32);
        avLen = <i32>(avTrim & 0xffffffff) - vOff;
      }

      if (eqIgnoreCaseLit(bufPtr, kStart, kLen, LIT_SECURE, 6)) {
        flags |= FLAG_SECURE;
      } else if (eqIgnoreCaseLit(bufPtr, kStart, kLen, LIT_HTTPONLY, 8)) {
        flags |= FLAG_HTTPONLY;
      } else if (eqIgnoreCaseLit(bufPtr, kStart, kLen, LIT_PARTITIONED, 11)) {
        flags |= FLAG_PARTITIONED;
      } else if (eqIgnoreCaseLit(bufPtr, kStart, kLen, LIT_MAX_AGE, 7) && aEq >= 0) {
        const ma = parseMaxAge(bufPtr, vOff, avLen);
        if (ma != i64.MIN_VALUE) {
          flags |= FLAG_HAS_MAX_AGE;
          maxAgeSec = ma;
          if (ma <= 0) {
            flags |= FLAG_EXPIRE_IMMEDIATE;
          } else {
            flags &= ~FLAG_EXPIRE_IMMEDIATE;
          }
        }
      } else if (eqIgnoreCaseLit(bufPtr, kStart, kLen, LIT_EXPIRES, 7) && aEq >= 0) {
        const exp = parseImfFixdate(bufPtr, vOff, avLen);
        if (exp >= 0) {
          flags |= FLAG_HAS_EXPIRES;
          expiresSec = exp;
        }
      } else if (eqIgnoreCaseLit(bufPtr, kStart, kLen, LIT_DOMAIN, 6) && aEq >= 0 && avLen > 0) {
        flags |= FLAG_HAS_DOMAIN;
        flags &= ~FLAG_HOST_ONLY;
        domOff = vOff;
        domLen = avLen;
      } else if (eqIgnoreCaseLit(bufPtr, kStart, kLen, LIT_PATH, 4) && aEq >= 0 && avLen > 0 && load<u8>(bufPtr + <usize>vOff) == 0x2f) {
        flags |= FLAG_HAS_PATH;
        pathOff = vOff;
        pathLen = avLen;
      } else if (eqIgnoreCaseLit(bufPtr, kStart, kLen, LIT_SAMESITE, 8) && aEq >= 0) {
        flags &= ~(FLAG_SAMESITE_LAX | FLAG_SAMESITE_STRICT | FLAG_SAMESITE_NONE);
        if (eqIgnoreCaseLit(bufPtr, vOff, avLen, LIT_STRICT, 6)) {
          flags |= FLAG_SAMESITE_STRICT;
          effSameSite = 2;
        } else if (eqIgnoreCaseLit(bufPtr, vOff, avLen, LIT_LAX, 3)) {
          flags |= FLAG_SAMESITE_LAX;
          effSameSite = 1;
        } else if (eqIgnoreCaseLit(bufPtr, vOff, avLen, LIT_NONE, 4)) {
          flags |= FLAG_SAMESITE_NONE;
          effSameSite = 3;
        } else {
          effSameSite = 0;
        }
      }
    }
    pos = semi + 1;
  }

  let err: u32 = ERR_NONE;
  if (!isHttps && (flags & FLAG_SECURE) != 0) {
    err = ERR_INSECURE_ORIGIN;
  } else if ((flags & FLAG_PREFIX_SECURE) != 0 && ((flags & FLAG_SECURE) == 0 || !isHttps)) {
    err = ERR_PREFIX_SECURE;
  } else if ((flags & FLAG_PREFIX_HOST) != 0) {
    const pathIsRoot = (flags & FLAG_HAS_PATH) != 0 && pathLen == 1 && load<u8>(bufPtr + <usize>pathOff) == 0x2f;
    if ((flags & FLAG_SECURE) == 0 || !isHttps || (flags & FLAG_HAS_DOMAIN) != 0 || !pathIsRoot) {
      err = ERR_PREFIX_HOST;
    }
  } else if ((flags & FLAG_SAMESITE_NONE) != 0 && (flags & FLAG_SECURE) == 0) {
    err = ERR_SAMESITE_NONE;
  } else if ((flags & FLAG_PARTITIONED) != 0 && (flags & FLAG_SECURE) == 0) {
    err = ERR_PARTITIONED;
  } else if ((flags & FLAG_HAS_DOMAIN) != 0 && !domainMatches(reqHostPtr, 0, reqHostLen, bufPtr, domOff, domLen)) {
    err = ERR_DOMAIN_MISMATCH;
  }

  let effExpiry: i64 = 0;
  let persistent: u8 = 0;
  if ((flags & FLAG_HAS_MAX_AGE) != 0) {
    persistent = 1;
    effExpiry = maxAgeSec <= 0 ? 0 : nowSec + maxAgeSec;
  } else if ((flags & FLAG_HAS_EXPIRES) != 0) {
    persistent = 1;
    effExpiry = expiresSec;
  }

  if (err == ERR_NONE) {
    flags |= FLAG_VALID;
  }

  store<u32>(resPtr + 0, flags);
  store<u32>(resPtr + 4, err);
  store<i64>(resPtr + 8, effExpiry);
  store<u16>(resPtr + 16, <u16>nStart);
  store<u16>(resPtr + 18, <u16>nLen);
  if (valKind == 2) {
    store<u16>(resPtr + 20, <u16>(vStart + 1));
    store<u16>(resPtr + 22, <u16>(vLen - 2));
  } else {
    store<u16>(resPtr + 20, <u16>vStart);
    store<u16>(resPtr + 22, <u16>vLen);
  }
  store<u16>(resPtr + 24, <u16>domOff);
  store<u16>(resPtr + 26, <u16>domLen);
  store<u16>(resPtr + 28, <u16>pathOff);
  store<u16>(resPtr + 30, <u16>pathLen);
  store<u8>(resPtr + 32, effSameSite == 0 ? 1 : effSameSite);
  store<u8>(resPtr + 33, persistent);
  store<u16>(resPtr + 34, 0);

  return err;
}
