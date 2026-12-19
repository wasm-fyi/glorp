// Static percent-decode LUT, tracking-param filter, and canonical query-string sorter/encoder.

export const MAX_PAIRS: i32 = 64;
export const ARENA_BYTES: i32 = 4096;

// Hex nibble LUT: 0..15 for '0'-'9','A'-'F','a'-'f', 255 otherwise
export const HEX_LUT: usize = memory.data<u8>([
  255,255,255,255,255,255,255,255,255,255,255,255,255,255,255,255,
  255,255,255,255,255,255,255,255,255,255,255,255,255,255,255,255,
  255,255,255,255,255,255,255,255,255,255,255,255,255,255,255,255,
    0,  1,  2,  3,  4,  5,  6,  7,  8,  9,255,255,255,255,255,255,
  255, 10, 11, 12, 13, 14, 15,255,255,255,255,255,255,255,255,255,
  255,255,255,255,255,255,255,255,255,255,255,255,255,255,255,255,
  255, 10, 11, 12, 13, 14, 15,255,255,255,255,255,255,255,255,255,
  255,255,255,255,255,255,255,255,255,255,255,255,255,255,255,255,
  255,255,255,255,255,255,255,255,255,255,255,255,255,255,255,255,
  255,255,255,255,255,255,255,255,255,255,255,255,255,255,255,255,
  255,255,255,255,255,255,255,255,255,255,255,255,255,255,255,255,
  255,255,255,255,255,255,255,255,255,255,255,255,255,255,255,255,
  255,255,255,255,255,255,255,255,255,255,255,255,255,255,255,255,
  255,255,255,255,255,255,255,255,255,255,255,255,255,255,255,255,
  255,255,255,255,255,255,255,255,255,255,255,255,255,255,255,255,
  255,255,255,255,255,255,255,255,255,255,255,255,255,255,255,255
]);

const HEX_CHARS = memory.data<u8>([
  48,49,50,51,52,53,54,55,56,57,65,66,67,68,69,70 // "0123456789ABCDEF"
]);

// Static buffers (zero GC allocations)
export const inBuf: usize = memory.data(ARENA_BYTES);
export const decBuf: usize = memory.data(ARENA_BYTES);
export const outBuf: usize = memory.data(ARENA_BYTES * 2);

const kvKeyOff = memory.data(MAX_PAIRS * 4);
const kvKeyLen = memory.data(MAX_PAIRS * 4);
const kvValOff = memory.data(MAX_PAIRS * 4);
const kvValLen = memory.data(MAX_PAIRS * 4);
const kvOrder  = memory.data(MAX_PAIRS * 4);

@inline
function getI32(arr: usize, idx: i32): i32 {
  return load<i32>(arr + (<usize>idx << 2));
}

@inline
function setI32(arr: usize, idx: i32, val: i32): void {
  store<i32>(arr + (<usize>idx << 2), val);
}

@inline
function isFormSafe(b: u8): bool {
  return (b >= 48 && b <= 57) || // 0-9
         (b >= 65 && b <= 90) || // A-Z
         (b >= 97 && b <= 122) || // a-z
         b == 42 || b == 45 || b == 46 || b == 95; // * - . _
}

function decodeComponent(srcPtr: usize, srcLen: i32, dstPtr: usize, dstOff: i32): i32 {
  let out = dstOff;
  let i: i32 = 0;
  while (i < srcLen) {
    const b = load<u8>(srcPtr + <usize>i);
    if (b == 43) { // '+'
      store<u8>(dstPtr + <usize>out, 32);
      out++;
      i++;
    } else if (b == 37 && i + 2 < srcLen) { // '%'
      const hi = load<u8>(HEX_LUT + <usize>load<u8>(srcPtr + <usize>(i + 1)));
      const lo = load<u8>(HEX_LUT + <usize>load<u8>(srcPtr + <usize>(i + 2)));
      if (hi != 255 && lo != 255) {
        store<u8>(dstPtr + <usize>out, (hi << 4) | lo);
        out++;
        i += 3;
      } else {
        store<u8>(dstPtr + <usize>out, b);
        out++;
        i++;
      }
    } else {
      store<u8>(dstPtr + <usize>out, b);
      out++;
      i++;
    }
  }
  return out - dstOff;
}

function encodeComponent(srcPtr: usize, srcLen: i32, dstPtr: usize, dstOff: i32): i32 {
  let out = dstOff;
  for (let i: i32 = 0; i < srcLen; i++) {
    const b = load<u8>(srcPtr + <usize>i);
    if (b == 32) {
      store<u8>(dstPtr + <usize>out, 43); // '+'
      out++;
    } else if (isFormSafe(b)) {
      store<u8>(dstPtr + <usize>out, b);
      out++;
    } else {
      store<u8>(dstPtr + <usize>out, 37); // '%'
      store<u8>(dstPtr + <usize>(out + 1), load<u8>(HEX_CHARS + <usize>(b >> 4)));
      store<u8>(dstPtr + <usize>(out + 2), load<u8>(HEX_CHARS + <usize>(b & 0x0F)));
      out += 3;
    }
  }
  return out - dstOff;
}

const TRACK_KEYS = memory.data<u8>([
  // Null-terminated or length-prefixed? Store flat ASCII and match via helper:
  // "utm_" prefix catches utm_source, utm_medium, utm_campaign, utm_term, utm_content
  117,116,109,95, // "utm_"
  102,98,99,108,105,100, // "fbclid" (off=4, len=6)
  103,99,108,105,100, // "gclid" (off=10, len=5)
  109,99,95,99,105,100, // "mc_cid" (off=15, len=6)
  109,99,95,101,105,100, // "mc_eid" (off=21, len=6)
  95,103,97 // "_ga" (off=27, len=3)
]);

function eqBytes(p1: usize, len1: i32, p2: usize, len2: i32): bool {
  if (len1 != len2) return false;
  for (let i: i32 = 0; i < len1; i++) {
    if (load<u8>(p1 + <usize>i) != load<u8>(p2 + <usize>i)) return false;
  }
  return true;
}

function isTrackingParam(keyPtr: usize, keyLen: i32): bool {
  if (keyLen >= 4 && eqBytes(keyPtr, 4, TRACK_KEYS, 4)) return true; // utm_*
  if (eqBytes(keyPtr, keyLen, TRACK_KEYS + 4, 6)) return true; // fbclid
  if (eqBytes(keyPtr, keyLen, TRACK_KEYS + 10, 5)) return true; // gclid
  if (eqBytes(keyPtr, keyLen, TRACK_KEYS + 15, 6)) return true; // mc_cid
  if (eqBytes(keyPtr, keyLen, TRACK_KEYS + 21, 6)) return true; // mc_eid
  if (eqBytes(keyPtr, keyLen, TRACK_KEYS + 27, 3)) return true; // _ga
  return false;
}

function cmpSlice(p1: usize, l1: i32, p2: usize, l2: i32): i32 {
  const m = l1 < l2 ? l1 : l2;
  for (let i: i32 = 0; i < m; i++) {
    const a = load<u8>(p1 + <usize>i);
    const b = load<u8>(p2 + <usize>i);
    if (a != b) return a < b ? -1 : 1;
  }
  if (l1 == l2) return 0;
  return l1 < l2 ? -1 : 1;
}

function cmpPair(idxA: i32, idxB: i32): i32 {
  const kc = cmpSlice(
    decBuf + <usize>getI32(kvKeyOff, idxA),
    getI32(kvKeyLen, idxA),
    decBuf + <usize>getI32(kvKeyOff, idxB),
    getI32(kvKeyLen, idxB)
  );
  if (kc != 0) return kc;
  return cmpSlice(
    decBuf + <usize>getI32(kvValOff, idxA),
    getI32(kvValLen, idxA),
    decBuf + <usize>getI32(kvValOff, idxB),
    getI32(kvValLen, idxB)
  );
}

export let lastPairCount: i32 = 0;

/// Parses, decodes, filters tracking keys, sorts by (key, value), and encodes into `outBuf`.
/// Returns canonical byte length in `outBuf`.
export function canonicalizeQuery(srcPtr: usize, srcLen: i32): i32 {
  let pos: i32 = 0;
  if (srcLen > 0 && load<u8>(srcPtr) == 63) { // leading '?'
    pos = 1;
  }

  let decPos: i32 = 0;
  let pairCount: i32 = 0;

  while (pos < srcLen && pairCount < MAX_PAIRS) {
    let amp = pos;
    while (amp < srcLen && load<u8>(srcPtr + <usize>amp) != 38) { // '&'
      amp++;
    }
    if (amp > pos) {
      let eq = pos;
      while (eq < amp && load<u8>(srcPtr + <usize>eq) != 61) { // '='
        eq++;
      }
      const rawKeyLen = eq - pos;
      const kOff = decPos;
      const kLen = decodeComponent(srcPtr + <usize>pos, rawKeyLen, decBuf, decPos);
      decPos += kLen;

      let vOff = decPos;
      let vLen: i32 = 0;
      if (eq < amp) {
        const rawValLen = amp - (eq + 1);
        vLen = decodeComponent(srcPtr + <usize>(eq + 1), rawValLen, decBuf, decPos);
        decPos += vLen;
      }

      if (!isTrackingParam(decBuf + <usize>kOff, kLen)) {
        setI32(kvKeyOff, pairCount, kOff);
        setI32(kvKeyLen, pairCount, kLen);
        setI32(kvValOff, pairCount, vOff);
        setI32(kvValLen, pairCount, vLen);
        setI32(kvOrder, pairCount, pairCount);
        pairCount++;
      }
    }
    pos = amp + 1;
  }

  lastPairCount = pairCount;

  // Insertion sort indices by canonical (key, value)
  for (let i: i32 = 1; i < pairCount; i++) {
    const curIdx = getI32(kvOrder, i);
    let j = i - 1;
    while (j >= 0 && cmpPair(getI32(kvOrder, j), curIdx) > 0) {
      setI32(kvOrder, j + 1, getI32(kvOrder, j));
      j--;
    }
    setI32(kvOrder, j + 1, curIdx);
  }

  let outPos: i32 = 0;
  for (let i: i32 = 0; i < pairCount; i++) {
    if (i > 0) {
      store<u8>(outBuf + <usize>outPos, 38); // '&'
      outPos++;
    }
    const idx = getI32(kvOrder, i);
    outPos += encodeComponent(
      decBuf + <usize>getI32(kvKeyOff, idx),
      getI32(kvKeyLen, idx),
      outBuf,
      outPos
    );
    store<u8>(outBuf + <usize>outPos, 61); // '='
    outPos++;
    outPos += encodeComponent(
      decBuf + <usize>getI32(kvValOff, idx),
      getI32(kvValLen, idx),
      outBuf,
      outPos
    );
  }
  return outPos;
}
