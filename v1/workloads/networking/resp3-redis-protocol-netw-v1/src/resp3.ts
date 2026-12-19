// RESP2/RESP3 Value Types
export const RT_SIMPLE_STR: u8 = 1;
export const RT_SIMPLE_ERR: u8 = 2;
export const RT_INT: u8 = 3;
export const RT_BULK_STR: u8 = 4;
export const RT_NULL: u8 = 5;
export const RT_BOOL: u8 = 6;
export const RT_DOUBLE: u8 = 7;
export const RT_BIGNUM: u8 = 8;
export const RT_BLOB_ERR: u8 = 9;
export const RT_VERBATIM: u8 = 10;
export const RT_ARRAY: u8 = 11;
export const RT_MAP: u8 = 12;
export const RT_SET: u8 = 13;
export const RT_ATTR: u8 = 14;
export const RT_PUSH: u8 = 15;

const PS_LINE: i32 = 0;
const PS_BULK: i32 = 1;
const PS_BULK_CRLF: i32 = 2;
const PS_STREAM_HDR: i32 = 3;
const PS_STREAM_DATA: i32 = 4;
const PS_STREAM_CRLF: i32 = 5;
const PS_ERROR: i32 = 6;

const MAX_LINE: i32 = 4096;
const MAX_STACK: i32 = 64;

const BUF_LINE: usize = memory.data(MAX_LINE);
const STK_KIND: usize = memory.data(MAX_STACK);
const STK_REM: usize = memory.data(MAX_STACK * 4);
const STK_HASH: usize = memory.data(MAX_STACK * 8);
const STK_ITEMS: usize = memory.data(MAX_STACK * 4);

@inline
export function fnv64Byte(h: u64, b: u8): u64 {
  return (h ^ (<u64>b)) * 1099511628211;
}

@inline
export function fnv64U64(h: u64, v: u64): u64 {
  for (let s: u32 = 0; s < 64; s += 8) {
    h = (h ^ ((v >>> s) & 0xff)) * 1099511628211;
  }
  return h;
}

let pState: i32 = PS_LINE;
let pLineLen: i32 = 0;
let pSawCR: bool = false;
let pCrlfStep: i32 = 0;

let pBulkType: u8 = RT_BULK_STR;
let pBulkRem: i32 = 0;
let pBulkHash: u64 = 14695981039346656037;
let pBulkTotalLen: i32 = 0;
let pVerbPrefixLen: i32 = 0;
let pVerbOk: bool = true;

export let pDepth: i32 = 0;
export let pReplyCount: u32 = 0;
export let pPushCount: u32 = 0;
export let pAttrCount: u32 = 0;
export let pScalarCount: u32 = 0;
export let pAggCount: u32 = 0;
export let pErrorCount: u32 = 0;

export let pReplyDigest: u64 = 14695981039346656037;
export let pPushDigest: u64 = 14695981039346656037;
export let pAttrDigest: u64 = 14695981039346656037;

export function resp3Reset(): void {
  pState = PS_LINE;
  pLineLen = 0;
  pSawCR = false;
  pCrlfStep = 0;
  pBulkType = RT_BULK_STR;
  pBulkRem = 0;
  pBulkHash = 14695981039346656037;
  pBulkTotalLen = 0;
  pVerbPrefixLen = 0;
  pVerbOk = true;
  pDepth = 0;
  pReplyCount = 0;
  pPushCount = 0;
  pAttrCount = 0;
  pScalarCount = 0;
  pAggCount = 0;
  pErrorCount = 0;
  pReplyDigest = 14695981039346656037;
  pPushDigest = 14695981039346656037;
  pAttrDigest = 14695981039346656037;
}

@inline
function pushFrame(kind: u8, expectedItems: i32): bool {
  if (pDepth >= MAX_STACK) {
    pState = PS_ERROR;
    pErrorCount++;
    return false;
  }
  const d = pDepth;
  store<u8>(STK_KIND + <usize>d, kind);
  store<i32>(STK_REM + (<usize>d << 2), expectedItems);
  store<u64>(STK_HASH + (<usize>d << 3), fnv64Byte(14695981039346656037, kind));
  store<u32>(STK_ITEMS + (<usize>d << 2), 0);
  pDepth = d + 1;
  pAggCount++;
  return true;
}

function completeValue(vType: u8, valHash: u64): void {
  let curType = vType;
  let curHash = fnv64U64(fnv64Byte(14695981039346656037, curType), valHash);

  while (pDepth > 0) {
    const top = pDepth - 1;
    const fKind = load<u8>(STK_KIND + <usize>top);
    let rem = load<i32>(STK_REM + (<usize>top << 2));
    const fItems = load<u32>(STK_ITEMS + (<usize>top << 2)) + 1;
    let fHash = load<u64>(STK_HASH + (<usize>top << 3));
    fHash = fnv64U64(fHash, curHash);

    store<u32>(STK_ITEMS + (<usize>top << 2), fItems);
    store<u64>(STK_HASH + (<usize>top << 3), fHash);

    if (rem > 0) {
      rem -= 1;
      store<i32>(STK_REM + (<usize>top << 2), rem);
      if (rem == 0) {
        pDepth = top;
        if (fKind == RT_ATTR) {
          pAttrCount++;
          pAttrDigest = fnv64U64(pAttrDigest, fHash);
          return;
        }
        curType = fKind;
        curHash = fnv64U64(fHash, <u64>fItems);
        continue;
      }
    }
    return;
  }

  if (curType == RT_PUSH) {
    pPushCount++;
    pPushDigest = fnv64U64(pPushDigest, curHash);
  } else {
    pReplyCount++;
    pReplyDigest = fnv64U64(pReplyDigest, curHash);
  }
}

function parseLineI64(start: i32, end: i32): i64 {
  if (start >= end) {
    pState = PS_ERROR;
    return 0;
  }
  let idx = start;
  let neg = false;
  const first = load<u8>(BUF_LINE + <usize>idx);
  if (first == 0x2d) {
    neg = true;
    idx++;
  } else if (first == 0x2b) {
    idx++;
  }
  if (idx >= end) {
    pState = PS_ERROR;
    return 0;
  }
  let acc: i64 = 0;
  while (idx < end) {
    const ch = load<u8>(BUF_LINE + <usize>idx);
    if (ch < 0x30 || ch > 0x39) {
      pState = PS_ERROR;
      return 0;
    }
    acc = acc * 10 + (<i64>(ch - 0x30));
    idx++;
  }
  return neg ? -acc : acc;
}

function hashLineBytes(tag: u8, start: i32, end: i32): u64 {
  let h = fnv64Byte(14695981039346656037, tag);
  for (let i = start; i < end; i++) {
    h = fnv64Byte(h, load<u8>(BUF_LINE + <usize>i));
  }
  return fnv64U64(h, <u64>(end - start));
}

function validateBigNum(start: i32, end: i32): bool {
  if (start >= end) return false;
  let i = start;
  const b0 = load<u8>(BUF_LINE + <usize>i);
  if (b0 == 0x2d || b0 == 0x2b) i++;
  if (i >= end) return false;
  while (i < end) {
    const c = load<u8>(BUF_LINE + <usize>i);
    if (c < 0x30 || c > 0x39) return false;
    i++;
  }
  return true;
}

function validateDouble(start: i32, end: i32): bool {
  const n = end - start;
  if (n <= 0) return false;
  const b0 = load<u8>(BUF_LINE + <usize>start);
  if (n == 3 && (b0 == 0x69 || b0 == 0x6e)) return true;
  if (n == 4 && (b0 == 0x2d || b0 == 0x2b)) return true;
  let i = start;
  if (b0 == 0x2d || b0 == 0x2b) i++;
  let sawDigit = false;
  while (i < end) {
    const c = load<u8>(BUF_LINE + <usize>i);
    if (c >= 0x30 && c <= 0x39) {
      sawDigit = true;
    } else if (c == 0x2e || c == 0x65 || c == 0x45 || c == 0x2d || c == 0x2b) {
    } else {
      return false;
    }
    i++;
  }
  return sawDigit;
}

function handleLine(): void {
  const len = pLineLen;
  if (len <= 0) {
    pState = PS_ERROR;
    pErrorCount++;
    return;
  }
  const prefix = load<u8>(BUF_LINE);

  if (prefix == 0x2e && len == 1) {
    if (pDepth <= 0) {
      pState = PS_ERROR;
      pErrorCount++;
      return;
    }
    const top = pDepth - 1;
    const rem = load<i32>(STK_REM + (<usize>top << 2));
    if (rem != -1) {
      pState = PS_ERROR;
      pErrorCount++;
      return;
    }
    const fKind = load<u8>(STK_KIND + <usize>top);
    const fHash = load<u64>(STK_HASH + (<usize>top << 3));
    const fItems = load<u32>(STK_ITEMS + (<usize>top << 2));
    pDepth = top;
    completeValue(fKind, fnv64U64(fHash, <u64>fItems));
    return;
  }

  if (prefix == 0x2b) {
    pScalarCount++;
    completeValue(RT_SIMPLE_STR, hashLineBytes(RT_SIMPLE_STR, 1, len));
  } else if (prefix == 0x2d) {
    pScalarCount++;
    completeValue(RT_SIMPLE_ERR, hashLineBytes(RT_SIMPLE_ERR, 1, len));
  } else if (prefix == 0x3a) {
    const v = parseLineI64(1, len);
    if (pState == PS_ERROR) {
      pErrorCount++;
      return;
    }
    pScalarCount++;
    completeValue(RT_INT, <u64>v);
  } else if (prefix == 0x5f) {
    if (len != 1) {
      pState = PS_ERROR;
      pErrorCount++;
      return;
    }
    pScalarCount++;
    completeValue(RT_NULL, 0x5f);
  } else if (prefix == 0x23) {
    if (len != 2) {
      pState = PS_ERROR;
      pErrorCount++;
      return;
    }
    const bv = load<u8>(BUF_LINE + 1);
    if (bv != 0x74 && bv != 0x66) {
      pState = PS_ERROR;
      pErrorCount++;
      return;
    }
    pScalarCount++;
    completeValue(RT_BOOL, bv == 0x74 ? 1 : 0);
  } else if (prefix == 0x2c) {
    if (!validateDouble(1, len)) {
      pState = PS_ERROR;
      pErrorCount++;
      return;
    }
    pScalarCount++;
    completeValue(RT_DOUBLE, hashLineBytes(RT_DOUBLE, 1, len));
  } else if (prefix == 0x28) {
    if (!validateBigNum(1, len)) {
      pState = PS_ERROR;
      pErrorCount++;
      return;
    }
    pScalarCount++;
    completeValue(RT_BIGNUM, hashLineBytes(RT_BIGNUM, 1, len));
  } else if (prefix == 0x24 || prefix == 0x21 || prefix == 0x3d) {
    const vType: u8 = prefix == 0x24 ? RT_BULK_STR : (prefix == 0x21 ? RT_BLOB_ERR : RT_VERBATIM);
    if (prefix == 0x24 && len == 2 && load<u8>(BUF_LINE + 1) == 0x3f) {
      pBulkType = RT_BULK_STR;
      pBulkHash = fnv64Byte(14695981039346656037, RT_BULK_STR);
      pBulkTotalLen = 0;
      pState = PS_STREAM_HDR;
      return;
    }
    const blen = parseLineI64(1, len);
    if (pState == PS_ERROR) {
      pErrorCount++;
      return;
    }
    if (blen < 0) {
      if (blen == -1 && prefix == 0x24) {
        pScalarCount++;
        completeValue(RT_NULL, 0x24);
        return;
      }
      pState = PS_ERROR;
      pErrorCount++;
      return;
    }
    if (vType == RT_VERBATIM && blen < 4) {
      pState = PS_ERROR;
      pErrorCount++;
      return;
    }
    pBulkType = vType;
    pBulkRem = <i32>blen;
    pBulkTotalLen = <i32>blen;
    pBulkHash = fnv64Byte(14695981039346656037, vType);
    pVerbPrefixLen = 0;
    pVerbOk = true;
    if (pBulkRem == 0) {
      pState = PS_BULK_CRLF;
      pCrlfStep = 0;
    } else {
      pState = PS_BULK;
    }
  } else if (prefix == 0x2a || prefix == 0x25 || prefix == 0x7e || prefix == 0x7c || prefix == 0x3e) {
    let aType: u8 = RT_ARRAY;
    let mul: i32 = 1;
    if (prefix == 0x25) {
      aType = RT_MAP;
      mul = 2;
    } else if (prefix == 0x7e) {
      aType = RT_SET;
    } else if (prefix == 0x7c) {
      aType = RT_ATTR;
      mul = 2;
    } else if (prefix == 0x3e) {
      aType = RT_PUSH;
    }

    if (len == 2 && load<u8>(BUF_LINE + 1) == 0x3f &&
        (prefix == 0x2a || prefix == 0x25 || prefix == 0x7e)) {
      pushFrame(aType, -1);
      return;
    }

    const cnt = parseLineI64(1, len);
    if (pState == PS_ERROR) {
      pErrorCount++;
      return;
    }
    if (cnt < 0) {
      if (cnt == -1 && prefix == 0x2a) {
        pScalarCount++;
        completeValue(RT_NULL, 0x2a);
        return;
      }
      pState = PS_ERROR;
      pErrorCount++;
      return;
    }
    if (cnt == 0) {
      pAggCount++;
      if (aType == RT_ATTR) {
        pAttrCount++;
      } else {
        completeValue(aType, fnv64Byte(14695981039346656037, aType));
      }
      return;
    }
    pushFrame(aType, (<i32>cnt) * mul);
  } else {
    pState = PS_ERROR;
    pErrorCount++;
  }
}

function handleStreamChunkHeader(): void {
  const len = pLineLen;
  if (len < 2 || load<u8>(BUF_LINE) != 0x3b) {
    pState = PS_ERROR;
    pErrorCount++;
    return;
  }
  const clen = parseLineI64(1, len);
  if (pState == PS_ERROR || clen < 0) {
    pState = PS_ERROR;
    pErrorCount++;
    return;
  }
  if (clen == 0) {
    pScalarCount++;
    const h = fnv64U64(pBulkHash, <u64>pBulkTotalLen);
    pState = PS_LINE;
    completeValue(RT_BULK_STR, h);
    return;
  }
  pBulkRem = <i32>clen;
  pBulkTotalLen += <i32>clen;
  pState = PS_STREAM_DATA;
}

export function resp3Feed(ptr: usize, n: i32): bool {
  let i: i32 = 0;
  while (i < n) {
    if (pState == PS_ERROR) return false;
    const b = load<u8>(ptr + <usize>i);

    if (pState == PS_LINE || pState == PS_STREAM_HDR) {
      if (pSawCR) {
        pSawCR = false;
        if (b != 0x0a) {
          pState = PS_ERROR;
          pErrorCount++;
          return false;
        }
        if (pState == PS_LINE) {
          handleLine();
        } else {
          handleStreamChunkHeader();
        }
        pLineLen = 0;
      } else if (b == 0x0d) {
        pSawCR = true;
      } else {
        if (pLineLen >= MAX_LINE) {
          pState = PS_ERROR;
          pErrorCount++;
          return false;
        }
        store<u8>(BUF_LINE + <usize>pLineLen, b);
        pLineLen++;
      }
      i++;
    } else if (pState == PS_BULK || pState == PS_STREAM_DATA) {
      const take = pBulkRem < (n - i) ? pBulkRem : (n - i);
      for (let k: i32 = 0; k < take; k++) {
        const ch = load<u8>(ptr + <usize>(i + k));
        if (pBulkType == RT_VERBATIM && pVerbPrefixLen < 4) {
          if (pVerbPrefixLen == 3 && ch != 0x3a) {
            pVerbOk = false;
          }
          pVerbPrefixLen++;
        }
        pBulkHash = fnv64Byte(pBulkHash, ch);
      }
      i += take;
      pBulkRem -= take;
      if (pBulkRem == 0) {
        if (pState == PS_BULK) {
          if (pBulkType == RT_VERBATIM && !pVerbOk) {
            pState = PS_ERROR;
            pErrorCount++;
            return false;
          }
          pState = PS_BULK_CRLF;
        } else {
          pState = PS_STREAM_CRLF;
        }
        pCrlfStep = 0;
      }
    } else if (pState == PS_BULK_CRLF || pState == PS_STREAM_CRLF) {
      if (pCrlfStep == 0) {
        if (b != 0x0d) {
          pState = PS_ERROR;
          pErrorCount++;
          return false;
        }
        pCrlfStep = 1;
      } else {
        if (b != 0x0a) {
          pState = PS_ERROR;
          pErrorCount++;
          return false;
        }
        if (pState == PS_BULK_CRLF) {
          pScalarCount++;
          const h = fnv64U64(pBulkHash, <u64>pBulkTotalLen);
          pState = PS_LINE;
          completeValue(pBulkType, h);
        } else {
          pState = PS_STREAM_HDR;
          pLineLen = 0;
          pSawCR = false;
        }
      }
      i++;
    }
  }
  return pState != PS_ERROR;
}
