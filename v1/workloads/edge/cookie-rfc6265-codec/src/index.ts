import {
  ERR_DOMAIN_MISMATCH,
  ERR_INSECURE_ORIGIN,
  ERR_NONE,
  ERR_PARTITIONED,
  ERR_PREFIX_HOST,
  ERR_PREFIX_SECURE,
  ERR_SAMESITE_NONE,
  ERR_SYNTAX,
  FLAG_VALID,
  RESULT_SIZE,
  SLICE_STRIDE,
  parseCookieHeader,
  parseSetCookieHeader,
} from "./rfc6265";
import {
  COOKIE_HEADER_COUNT,
  HOST_DATA,
  HOST_LEN,
  SANITY_SEC_DATA,
  SANITY_SEC_LEN,
  SET_COOKIE_COUNT,
  getCookieHeaderLen,
  getCookieHeaderPtr,
  getSetCookieLen,
  getSetCookiePtr,
} from "./corpus";

const MAX_SLICES: i32 = 32;
const SLICE_BUF = memory.data(<i32>SLICE_STRIDE * MAX_SLICES);
const RESULT_BUF = memory.data(<i32>RESULT_SIZE);

@inline
function fnv1a64u32(h: u64, v: u32): u64 {
  for (let s: u32 = 0; s < 32; s += 8) {
    h ^= <u64>((v >> s) & 0xff);
    h *= 1099511628211;
  }
  return h;
}

@inline
function fnv1a64u64(h: u64, v: u64): u64 {
  h = fnv1a64u32(h, <u32>(v & 0xffffffff));
  return fnv1a64u32(h, <u32>(v >> 32));
}

function verifySanity(): bool {
  const nowSec: i64 = 1766000000;

  if (parseSetCookieHeader(getSetCookiePtr(0), getSetCookieLen(0), true, HOST_DATA, HOST_LEN, nowSec, RESULT_BUF) != ERR_NONE) return false;
  if ((load<u32>(RESULT_BUF + 0) & FLAG_VALID) == 0) return false;

  if (parseSetCookieHeader(getSetCookiePtr(1), getSetCookieLen(1), true, HOST_DATA, HOST_LEN, nowSec, RESULT_BUF) != ERR_PREFIX_HOST) return false;
  if (parseSetCookieHeader(getSetCookiePtr(4), getSetCookieLen(4), false, HOST_DATA, HOST_LEN, nowSec, RESULT_BUF) != ERR_INSECURE_ORIGIN) return false;
  if (parseSetCookieHeader(getSetCookiePtr(8), getSetCookieLen(8), true, HOST_DATA, HOST_LEN, nowSec, RESULT_BUF) != ERR_SAMESITE_NONE) return false;

  const e7 = parseSetCookieHeader(getSetCookiePtr(7), getSetCookieLen(7), true, HOST_DATA, HOST_LEN, nowSec, RESULT_BUF);
  if (e7 != ERR_SAMESITE_NONE && e7 != ERR_PARTITIONED) return false;

  if (parseSetCookieHeader(getSetCookiePtr(13), getSetCookieLen(13), true, HOST_DATA, HOST_LEN, nowSec, RESULT_BUF) != ERR_DOMAIN_MISMATCH) return false;
  if (parseSetCookieHeader(getSetCookiePtr(23), getSetCookieLen(23), true, HOST_DATA, HOST_LEN, nowSec, RESULT_BUF) != ERR_SYNTAX) return false;
  if (parseSetCookieHeader(SANITY_SEC_DATA, SANITY_SEC_LEN, true, HOST_DATA, HOST_LEN, nowSec, RESULT_BUF) != ERR_PREFIX_SECURE) return false;

  return true;
}

export function benchmark(): u64 {
  if (!verifySanity()) {
    return 0xDEAD_0001;
  }

  let h: u64 = 14695981039346656037;
  const baseNow: i64 = 1766000000;

  for (let round: i32 = 0; round < 32; round++) {
    const isHttps = (round & 1) == 0;
    const nowSec = baseNow + <i64>round * 300;

    for (let i: i32 = 0; i < SET_COOKIE_COUNT; i++) {
      const ptr = getSetCookiePtr(i);
      const len = getSetCookieLen(i);
      const err = parseSetCookieHeader(ptr, len, isHttps, HOST_DATA, HOST_LEN, nowSec, RESULT_BUF);
      const flags = load<u32>(RESULT_BUF + 0);
      const expiry = <u64>load<i64>(RESULT_BUF + 8);
      const nLen = <u32>load<u16>(RESULT_BUF + 18);
      const vLen = <u32>load<u16>(RESULT_BUF + 22);
      const dLen = <u32>load<u16>(RESULT_BUF + 26);
      const pLen = <u32>load<u16>(RESULT_BUF + 30);
      const effSs = <u32>load<u8>(RESULT_BUF + 32);
      const persist = <u32>load<u8>(RESULT_BUF + 33);

      h = fnv1a64u32(h, err);
      h = fnv1a64u32(h, flags);
      h = fnv1a64u64(h, expiry);
      h = fnv1a64u32(h, (nLen << 16) | vLen);
      h = fnv1a64u32(h, (dLen << 16) | pLen);
      h = fnv1a64u32(h, (effSs << 8) | persist);
    }

    for (let j: i32 = 0; j < COOKIE_HEADER_COUNT; j++) {
      const ptr = getCookieHeaderPtr(j);
      const len = getCookieHeaderLen(j);
      const nSlices = parseCookieHeader(ptr, len, SLICE_BUF, MAX_SLICES);
      h = fnv1a64u32(h, <u32>nSlices);
      const limit = nSlices > MAX_SLICES ? MAX_SLICES : nSlices;
      for (let s: i32 = 0; s < limit; s++) {
        const slot = SLICE_BUF + <usize>s * SLICE_STRIDE;
        const nOff = load<u16>(slot + 0);
        const nLen = load<u16>(slot + 2);
        const vOff = load<u16>(slot + 4);
        const vLen = load<u16>(slot + 6);
        const quoted = load<u8>(slot + 9);
        h = fnv1a64u32(h, (<u32>nLen << 16) | <u32>vLen);
        h = fnv1a64u32(h, <u32>quoted);
        for (let b: u16 = 0; b < nLen; b++) {
          h = fnv1a64u32(h, <u32>load<u8>(ptr + <usize>(nOff + b)));
        }
        for (let b: u16 = 0; b < vLen; b++) {
          h = fnv1a64u32(h, <u32>load<u8>(ptr + <usize>(vOff + b)));
        }
      }
    }
  }

  return h;
}
