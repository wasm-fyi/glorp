import {
  STR_BUF_PTR,
  QUERY_BUF_PTR,
  loadTape,
  loadNumPool,
} from "./buffers";
import {
  TAG_START_OBJ,
  TAG_END_OBJ,
  TAG_START_ARR,
  TAG_END_ARR,
  TAG_STRING,
  TAG_INT64,
  TAG_UINT64,
  TAG_DOUBLE,
  TAG_TRUE,
  TAG_FALSE,
  TAG_NULL,
  gTapeLen,
  tapeTag,
  tapePayload,
} from "./tape";

export const JUMP_IDX_MASK: u64 = 0x0FFFFFFF;

@inline
export function fnvMixU64(h: u64, v: u64): u64 {
  let acc = h;
  acc = (acc ^ (v & 0xFF)) * 1099511628211;
  acc = (acc ^ ((v >> 8) & 0xFF)) * 1099511628211;
  acc = (acc ^ ((v >> 16) & 0xFF)) * 1099511628211;
  acc = (acc ^ ((v >> 24) & 0xFF)) * 1099511628211;
  acc = (acc ^ ((v >> 32) & 0xFF)) * 1099511628211;
  acc = (acc ^ ((v >> 40) & 0xFF)) * 1099511628211;
  acc = (acc ^ ((v >> 48) & 0xFF)) * 1099511628211;
  acc = (acc ^ ((v >> 56) & 0xFF)) * 1099511628211;
  return acc;
}

@inline
export function nextTapeValue(tapeIdx: i32): i32 {
  const entry = loadTape(tapeIdx);
  const tag = tapeTag(entry);
  if (tag == TAG_START_OBJ || tag == TAG_START_ARR) {
    // O(1) subtree skip using Stage 2 backpatched jump pointer!
    return <i32>(tapePayload(entry) & JUMP_IDX_MASK) + 1;
  }
  return tapeIdx + 1;
}

function tapeStringEquals(strOff: i32, ptr: usize, len: i32): bool {
  const sLen = <i32>load<u32>(STR_BUF_PTR + <usize>strOff);
  if (sLen != len) return false;
  const base = STR_BUF_PTR + <usize>(strOff + 4);
  for (let i = 0; i < len; i++) {
    if (load<u8>(base + <usize>i) != load<u8>(ptr + <usize>i)) return false;
  }
  return true;
}

// Find an object key inside a tape object starting at `objIdx`, skipping non-matching
// sibling values in O(1) via simdjson tape jump pointers. Returns value tape index or -1.
export function tapeLookupKey(objIdx: i32, keyPtr: usize, keyLen: i32): i32 {
  const open = loadTape(objIdx);
  if (tapeTag(open) != TAG_START_OBJ) return -1;
  const closeIdx = <i32>(tapePayload(open) & JUMP_IDX_MASK);
  let cur = objIdx + 1;
  while (cur < closeIdx) {
    const keyEntry = loadTape(cur);
    if (tapeTag(keyEntry) != TAG_STRING) return -1;
    const valIdx = cur + 1;
    if (tapeStringEquals(<i32>tapePayload(keyEntry), keyPtr, keyLen)) {
      return valIdx;
    }
    cur = nextTapeValue(valIdx);
  }
  return -1;
}

// Index into a tape array at `arrIdx`, skipping elements in O(1) via jump pointers.
export function tapeArrayAt(arrIdx: i32, targetIndex: i32): i32 {
  const open = loadTape(arrIdx);
  if (tapeTag(open) != TAG_START_ARR) return -1;
  const closeIdx = <i32>(tapePayload(open) & JUMP_IDX_MASK);
  let cur = arrIdx + 1;
  let k = 0;
  while (cur < closeIdx) {
    if (k == targetIndex) return cur;
    cur = nextTapeValue(cur);
    k++;
  }
  return -1;
}

// Execute a JSON Pointer query (RFC 6901, e.g. "/features/2/properties/name") against the flat tape.
export function queryJsonPointer(pathLen: i32): i32 {
  let cur: i32 = 1; // Root value starts at tape slot 1
  if (cur >= gTapeLen - 1) return -1;
  let i = 0;
  while (i < pathLen) {
    if (load<u8>(QUERY_BUF_PTR + <usize>i) != 0x2F) return -1; // '/'
    i++;
    const segStart = i;
    while (i < pathLen && load<u8>(QUERY_BUF_PTR + <usize>i) != 0x2F) {
      i++;
    }
    const segLen = i - segStart;
    const tag = tapeTag(loadTape(cur));
    if (tag == TAG_START_OBJ) {
      cur = tapeLookupKey(cur, QUERY_BUF_PTR + <usize>segStart, segLen);
      if (cur < 0) return -1;
    } else if (tag == TAG_START_ARR) {
      let arrIdx = 0;
      for (let k = segStart; k < segStart + segLen; k++) {
        const c = load<u8>(QUERY_BUF_PTR + <usize>k);
        if (c < 0x30 || c > 0x39) return -1;
        arrIdx = arrIdx * 10 + <i32>(c - 0x30);
      }
      cur = tapeArrayAt(cur, arrIdx);
      if (cur < 0) return -1;
    } else {
      return -1;
    }
  }
  return cur;
}

// Walk and hash the entire flat simdjson tape, unescaped strings, numeric values, and jump pointers.
export function hashFullTape(seed: u64): u64 {
  let h = fnvMixU64(seed, <u64>gTapeLen);
  let intSum: i64 = 0;
  let doubleQuantSum: i64 = 0;
  let strCount: u64 = 0;

  for (let i = 0; i < gTapeLen; i++) {
    const entry = loadTape(i);
    const tag = tapeTag(entry);
    const payload = tapePayload(entry);
    h = fnvMixU64(h, (<u64>tag << 32) | (payload & 0xFFFFFFFF));

    if (tag == TAG_STRING) {
      strCount++;
      const sOff = <i32>payload;
      const sLen = <i32>load<u32>(STR_BUF_PTR + <usize>sOff);
      h = fnvMixU64(h, <u64>sLen);
      const base = STR_BUF_PTR + <usize>(sOff + 4);
      for (let k = 0; k < sLen; k++) {
        h = (h ^ <u64>load<u8>(base + <usize>k)) * 1099511628211;
      }
    } else if (tag == TAG_INT64) {
      const iv = <i64>loadNumPool(<i32>payload);
      intSum += iv;
      h = fnvMixU64(h, <u64>iv);
    } else if (tag == TAG_UINT64) {
      const uv = loadNumPool(<i32>payload);
      h = fnvMixU64(h, uv);
    } else if (tag == TAG_DOUBLE) {
      const raw = loadNumPool(<i32>payload);
      const dv = reinterpret<f64>(raw);
      const q = <i64>(dv * 1024.0);
      doubleQuantSum += q;
      h = fnvMixU64(h, <u64>q);
    } else if (tag == TAG_START_OBJ || tag == TAG_START_ARR) {
      // Mix container child count stored in upper payload bits
      h = fnvMixU64(h, payload >> 28);
    } else if (tag == TAG_END_OBJ || tag == TAG_END_ARR || tag == TAG_TRUE || tag == TAG_FALSE || tag == TAG_NULL) {
      h = fnvMixU64(h, payload ^ <u64>tag);
    }
  }

  h = fnvMixU64(h, <u64>intSum);
  h = fnvMixU64(h, <u64>doubleQuantSum);
  h = fnvMixU64(h, strCount);
  return h;
}
