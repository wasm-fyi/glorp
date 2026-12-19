import {
  JSON_BUF_PTR,
  STR_BUF_CAP,
  STR_BUF_PTR,
  TAPE_CAP,
  NUM_POOL_CAP,
  loadJsonByte,
  storeTape,
  storeNumPool,
} from "./buffers";

// Flat 64-bit simdjson tape tags (stored in top 8 bits [56..63] of each u64 tape entry)
export const TAG_ROOT: u8 = 0x72;       // 'r'
export const TAG_START_OBJ: u8 = 0x7B;  // '{' -> payload: (closeIdx | (count << 28))
export const TAG_END_OBJ: u8 = 0x7D;    // '}' -> payload: openIdx
export const TAG_START_ARR: u8 = 0x5B;  // '[' -> payload: (closeIdx | (count << 28))
export const TAG_END_ARR: u8 = 0x5D;    // ']' -> payload: openIdx
export const TAG_STRING: u8 = 0x22;     // '"' -> payload: byte offset in STR_BUF_PTR
export const TAG_INT64: u8 = 0x6C;      // 'l' -> payload: index into NUM_POOL_PTR
export const TAG_UINT64: u8 = 0x75;     // 'u' -> payload: index into NUM_POOL_PTR
export const TAG_DOUBLE: u8 = 0x64;     // 'd' -> payload: index into NUM_POOL_PTR
export const TAG_TRUE: u8 = 0x74;       // 't'
export const TAG_FALSE: u8 = 0x66;      // 'f'
export const TAG_NULL: u8 = 0x6E;       // 'n'

export const PAYLOAD_MASK: u64 = 0x00FFFFFFFFFFFFFF;

export let gTapeLen: i32 = 0;
export let gStrBufLen: i32 = 0;
export let gNumPoolLen: i32 = 0;

export function resetTape(): void {
  gTapeLen = 0;
  gStrBufLen = 0;
  gNumPoolLen = 0;
}

@inline
export function tapeTag(entry: u64): u8 {
  return <u8>(entry >> 56);
}

@inline
export function tapePayload(entry: u64): u64 {
  return entry & PAYLOAD_MASK;
}

@inline
export function makeTapeEntry(tag: u8, payload: u64): u64 {
  return ((<u64>tag) << 56) | (payload & PAYLOAD_MASK);
}

@inline
export function emitTape(tag: u8, payload: u64): i32 {
  const idx = gTapeLen;
  if (idx < TAPE_CAP) {
    storeTape(idx, makeTapeEntry(tag, payload));
    gTapeLen = idx + 1;
  }
  return idx;
}

@inline
export function emitNumTape(tag: u8, rawBits: u64): i32 {
  const ni = gNumPoolLen;
  if (ni < NUM_POOL_CAP) {
    storeNumPool(ni, rawBits);
    gNumPoolLen = ni + 1;
  }
  return emitTape(tag, <u64>ni);
}

@inline
function hexNib(c: u8): i32 {
  if (c >= 0x30 && c <= 0x39) return <i32>(c - 0x30);
  if (c >= 0x61 && c <= 0x66) return <i32>(c - 0x61) + 10;
  if (c >= 0x41 && c <= 0x46) return <i32>(c - 0x41) + 10;
  return -1;
}

function parseHex4(off: i32, limit: i32): i32 {
  if (off + 4 > limit) return -1;
  const h0 = hexNib(loadJsonByte(off));
  const h1 = hexNib(loadJsonByte(off + 1));
  const h2 = hexNib(loadJsonByte(off + 2));
  const h3 = hexNib(loadJsonByte(off + 3));
  if ((h0 | h1 | h2 | h3) < 0) return -1;
  return (h0 << 12) | (h1 << 8) | (h2 << 4) | h3;
}

@inline
function writeUtf8(dst: usize, cp: u32): usize {
  if (cp <= 0x7F) {
    store<u8>(dst, <u8>cp);
    return dst + 1;
  } else if (cp <= 0x7FF) {
    store<u8>(dst, <u8>(0xC0 | (cp >> 6)));
    store<u8>(dst + 1, <u8>(0x80 | (cp & 0x3F)));
    return dst + 2;
  } else if (cp <= 0xFFFF) {
    store<u8>(dst, <u8>(0xE0 | (cp >> 12)));
    store<u8>(dst + 1, <u8>(0x80 | ((cp >> 6) & 0x3F)));
    store<u8>(dst + 2, <u8>(0x80 | (cp & 0x3F)));
    return dst + 3;
  } else {
    store<u8>(dst, <u8>(0xF0 | (cp >> 18)));
    store<u8>(dst + 1, <u8>(0x80 | ((cp >> 12) & 0x3F)));
    store<u8>(dst + 2, <u8>(0x80 | ((cp >> 6) & 0x3F)));
    store<u8>(dst + 3, <u8>(0x80 | (cp & 0x3F)));
    return dst + 4;
  }
}

// SIMD128-accelerated RFC 8259 string parser & unescaper (handles \uXXXX & UTF-16 surrogate pairs).
// Writes [u32 byteLen][UTF-8 payload] into STR_BUF_PTR and returns its offset, or -1 on error.
export function parseAndStoreString(openQuoteOff: i32, jsonLen: i32): i32 {
  // Align string entry to 4-byte boundary for fast u32 length loads
  let entryOff = (gStrBufLen + 3) & ~3;
  if (entryOff + 8 >= STR_BUF_CAP) return -1;

  const dstStart = STR_BUF_PTR + <usize>(entryOff + 4);
  let dst = dstStart;
  const dstLimit = STR_BUF_PTR + <usize>(STR_BUF_CAP - 8);

  let i = openQuoteOff + 1;
  const vQuote = i8x16.splat(0x22);
  const vBs = i8x16.splat(0x5C);

  while (i < jsonLen) {
    // SIMD128 fast-copy 16 bytes at a time until we hit '"' or '\'
    while (i + 16 <= jsonLen && dst + 16 <= dstLimit) {
      const chunk = v128.load(JSON_BUF_PTR + <usize>i);
      const mask = i8x16.bitmask(v128.or(i8x16.eq(chunk, vQuote), i8x16.eq(chunk, vBs)));
      if (mask == 0) {
        v128.store(dst, chunk);
        i += 16;
        dst += 16;
      } else {
        // Copy prefix bytes before the first '"' or '\'
        const prefix = <i32>ctz<i32>(mask);
        if (prefix > 0) {
          memory.copy(dst, JSON_BUF_PTR + <usize>i, <usize>prefix);
          i += prefix;
          dst += <usize>prefix;
        }
        break;
      }
    }

    if (i >= jsonLen) return -1;
    const c = loadJsonByte(i);
    if (c == 0x22) { // closing '"'
      const byteLen = <u32>(dst - dstStart);
      store<u32>(STR_BUF_PTR + <usize>entryOff, byteLen);
      gStrBufLen = entryOff + 4 + <i32>byteLen;
      return entryOff;
    }
    if (c == 0x5C) { // '\'
      i++;
      if (i >= jsonLen || dst >= dstLimit) return -1;
      const esc = loadJsonByte(i);
      i++;
      if (esc == 0x22) { store<u8>(dst, 0x22); dst++; }
      else if (esc == 0x5C) { store<u8>(dst, 0x5C); dst++; }
      else if (esc == 0x2F) { store<u8>(dst, 0x2F); dst++; }
      else if (esc == 0x62) { store<u8>(dst, 0x08); dst++; }
      else if (esc == 0x66) { store<u8>(dst, 0x0C); dst++; }
      else if (esc == 0x6E) { store<u8>(dst, 0x0A); dst++; }
      else if (esc == 0x72) { store<u8>(dst, 0x0D); dst++; }
      else if (esc == 0x74) { store<u8>(dst, 0x09); dst++; }
      else if (esc == 0x75) { // \uXXXX
        const u1 = parseHex4(i, jsonLen);
        if (u1 < 0) return -1;
        i += 4;
        let cp: u32 = <u32>u1;
        if (cp >= 0xD800 && cp <= 0xDBFF) {
          // High surrogate: must be followed by \uDC00..\uDFFF low surrogate
          if (i + 6 > jsonLen || loadJsonByte(i) != 0x5C || loadJsonByte(i + 1) != 0x75) return -1;
          const u2 = parseHex4(i + 2, jsonLen);
          if (u2 < 0xDC00 || u2 > 0xDFFF) return -1;
          i += 6;
          cp = 0x10000 + (((cp - 0xD800) << 10) | (<u32>u2 - 0xDC00));
        } else if (cp >= 0xDC00 && cp <= 0xDFFF) {
          return -1; // lone low surrogate
        }
        dst = writeUtf8(dst, cp);
      } else {
        return -1;
      }
      continue;
    }
    if (dst >= dstLimit) return -1;
    store<u8>(dst, c);
    dst++;
    i++;
  }
  return -1;
}
