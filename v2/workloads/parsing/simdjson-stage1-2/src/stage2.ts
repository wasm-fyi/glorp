import {
  STACK_CAP,
  STACK_PTR,
  loadJsonByte,
  loadStructIdx,
  storeTape,
} from "./buffers";
import { gStage1Count } from "./simd_stage1";
import {
  TAG_ROOT,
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
  resetTape,
  makeTapeEntry,
  emitTape,
  emitNumTape,
  parseAndStoreString,
} from "./tape";

export const S2_OK: i32 = 0;
export const S2_ERR_EMPTY: i32 = 1;
export const S2_ERR_SYNTAX: i32 = 2;
export const S2_ERR_STRING: i32 = 3;
export const S2_ERR_NUMBER: i32 = 4;
export const S2_ERR_ATOM: i32 = 5;
export const S2_ERR_DEPTH: i32 = 6;
export const S2_ERR_TRAILING: i32 = 7;

const CONT_OBJ: u32 = 1;
const CONT_ARR: u32 = 2;

@inline
function isDelimOrEnd(off: i32, jsonLen: i32): bool {
  if (off >= jsonLen) return true;
  const c = loadJsonByte(off);
  return c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D ||
         c == 0x2C || c == 0x5D || c == 0x7D || c == 0x3A;
}

@inline
function pow10f64(exp: i32): f64 {
  if (exp == 0) return 1.0;
  let neg = exp < 0;
  let e = neg ? -exp : exp;
  let res: f64 = 1.0;
  let base: f64 = 10.0;
  while (e > 0) {
    if ((e & 1) != 0) res *= base;
    base *= base;
    e >>= 1;
  }
  return neg ? 1.0 / res : res;
}

// Strict RFC 8259 number parser emitting TAG_INT64, TAG_UINT64, or TAG_DOUBLE onto tape.
function parseAndEmitNumber(startOff: i32, jsonLen: i32): i32 {
  let i = startOff;
  if (i >= jsonLen) return S2_ERR_NUMBER;

  let neg = false;
  if (loadJsonByte(i) == 0x2D) { // '-'
    neg = true;
    i++;
    if (i >= jsonLen) return S2_ERR_NUMBER;
  }

  let uval: u64 = 0;
  let fval: f64 = 0.0;
  let overflowU64 = false;

  const first = loadJsonByte(i);
  if (first == 0x30) { // '0' - RFC 8259 forbids leading zeros like 01
    i++;
    if (i < jsonLen) {
      const nxt = loadJsonByte(i);
      if (nxt >= 0x30 && nxt <= 0x39) return S2_ERR_NUMBER;
    }
  } else if (first >= 0x31 && first <= 0x39) {
    while (i < jsonLen) {
      const c = loadJsonByte(i);
      if (c < 0x30 || c > 0x39) break;
      const d = <u64>(c - 0x30);
      if (!overflowU64) {
        const nextU = uval * 10 + d;
        if (uval > 1844674407370955161 || nextU < uval) {
          overflowU64 = true;
        } else {
          uval = nextU;
        }
      }
      fval = fval * 10.0 + <f64>d;
      i++;
    }
  } else {
    return S2_ERR_NUMBER;
  }

  let isFloat = false;
  if (i < jsonLen && loadJsonByte(i) == 0x2E) { // '.'
    isFloat = true;
    i++;
    if (i >= jsonLen) return S2_ERR_NUMBER;
    const fd = loadJsonByte(i);
    if (fd < 0x30 || fd > 0x39) return S2_ERR_NUMBER;
    let scale: f64 = 0.1;
    while (i < jsonLen) {
      const c = loadJsonByte(i);
      if (c < 0x30 || c > 0x39) break;
      fval += <f64>(c - 0x30) * scale;
      scale *= 0.1;
      i++;
    }
  }

  if (i < jsonLen) {
    const ec = loadJsonByte(i);
    if (ec == 0x65 || ec == 0x45) { // 'e' | 'E'
      isFloat = true;
      i++;
      let expNeg = false;
      if (i < jsonLen) {
        const sc = loadJsonByte(i);
        if (sc == 0x2D) { expNeg = true; i++; }
        else if (sc == 0x2B) { i++; }
      }
      if (i >= jsonLen) return S2_ERR_NUMBER;
      const ed0 = loadJsonByte(i);
      if (ed0 < 0x30 || ed0 > 0x39) return S2_ERR_NUMBER;
      let exp: i32 = 0;
      while (i < jsonLen) {
        const c = loadJsonByte(i);
        if (c < 0x30 || c > 0x39) break;
        if (exp < 10000) exp = exp * 10 + <i32>(c - 0x30);
        i++;
      }
      if (expNeg) exp = -exp;
      fval *= pow10f64(exp);
    }
  }

  if (!isDelimOrEnd(i, jsonLen)) return S2_ERR_NUMBER;

  if (isFloat || overflowU64) {
    if (neg) fval = -fval;
    emitNumTape(TAG_DOUBLE, reinterpret<u64>(fval));
    return S2_OK;
  }

  if (neg) {
    // Signed i64
    const ival: i64 = -(<i64>uval);
    emitNumTape(TAG_INT64, <u64>ival);
  } else if (uval <= 0x7FFFFFFFFFFFFFFF) {
    emitNumTape(TAG_INT64, uval);
  } else {
    emitNumTape(TAG_UINT64, uval);
  }
  return S2_OK;
}

function parseAndEmitAtom(off: i32, jsonLen: i32, firstByte: u8): i32 {
  if (firstByte == 0x74) { // "true"
    if (off + 4 <= jsonLen &&
        loadJsonByte(off + 1) == 0x72 &&
        loadJsonByte(off + 2) == 0x75 &&
        loadJsonByte(off + 3) == 0x65 &&
        isDelimOrEnd(off + 4, jsonLen)) {
      emitTape(TAG_TRUE, 0);
      return S2_OK;
    }
    return S2_ERR_ATOM;
  }
  if (firstByte == 0x66) { // "false"
    if (off + 5 <= jsonLen &&
        loadJsonByte(off + 1) == 0x61 &&
        loadJsonByte(off + 2) == 0x6C &&
        loadJsonByte(off + 3) == 0x73 &&
        loadJsonByte(off + 4) == 0x65 &&
        isDelimOrEnd(off + 5, jsonLen)) {
      emitTape(TAG_FALSE, 0);
      return S2_OK;
    }
    return S2_ERR_ATOM;
  }
  if (firstByte == 0x6E) { // "null"
    if (off + 4 <= jsonLen &&
        loadJsonByte(off + 1) == 0x75 &&
        loadJsonByte(off + 2) == 0x6C &&
        loadJsonByte(off + 3) == 0x6C &&
        isDelimOrEnd(off + 4, jsonLen)) {
      emitTape(TAG_NULL, 0);
      return S2_OK;
    }
    return S2_ERR_ATOM;
  }
  return parseAndEmitNumber(off, jsonLen);
}

@inline
function stackPush(depth: i32, openTapeIdx: i32, contKind: u32): void {
  const ptr = STACK_PTR + (<usize>depth << 4);
  store<u32>(ptr, <u32>openTapeIdx);
  store<u32>(ptr + 4, contKind);
  store<u32>(ptr + 8, 0); // element / key-value pair count
}

@inline
function stackOpenIdx(depth: i32): i32 {
  return <i32>load<u32>(STACK_PTR + (<usize>depth << 4));
}

@inline
function stackKind(depth: i32): u32 {
  return load<u32>(STACK_PTR + (<usize>depth << 4) + 4);
}

@inline
function stackCount(depth: i32): u32 {
  return load<u32>(STACK_PTR + (<usize>depth << 4) + 8);
}

@inline
function stackIncCount(depth: i32): void {
  const ptr = STACK_PTR + (<usize>depth << 4) + 8;
  store<u32>(ptr, load<u32>(ptr) + 1);
}

// Stage 2: simdjson-inspired flat tape builder walking Stage 1 structural indices.
// Builds bidirectional jump pointers on `{`<->`}` and `[`<->`]` plus root bookends.
export function runStage2(jsonLen: i32): i32 {
  resetTape();
  const n = gStage1Count;
  if (n <= 0) return S2_ERR_EMPTY;

  // Reserve slot 0 for TAG_ROOT (backpatched with end-root index on completion)
  emitTape(TAG_ROOT, 0);

  // Parser FSM states
  const ST_VALUE: i32 = 0;        // Expecting any JSON value (root, array elem, object value)
  const ST_OBJ_FIRST: i32 = 1;    // Immediately after '{': expect '"' or '}'
  const ST_OBJ_KEY: i32 = 2;      // After ',' in object: expect '"'
  const ST_OBJ_COLON: i32 = 3;    // After object key: expect ':'
  const ST_ARR_FIRST: i32 = 4;    // Immediately after '[': expect value or ']'
  const ST_AFTER_VAL: i32 = 5;    // After completing a value: expect ',', '}', ']', or EOF

  let state: i32 = ST_VALUE;
  let depth: i32 = 0;
  let idx: i32 = 0;

  while (idx < n) {
    const pos = <i32>loadStructIdx(idx);
    const ch = loadJsonByte(pos);
    idx++;

    if (state == ST_OBJ_FIRST) {
      if (ch == 0x7D) { // empty object `{}`
        depth--;
        const openIdx = stackOpenIdx(depth);
        const closeIdx = emitTape(TAG_END_OBJ, <u64>openIdx);
        storeTape(openIdx, makeTapeEntry(TAG_START_OBJ, <u64>closeIdx));
        state = ST_AFTER_VAL;
        continue;
      }
      if (ch != 0x22) return S2_ERR_SYNTAX;
      const strOff = parseAndStoreString(pos, jsonLen);
      if (strOff < 0) return S2_ERR_STRING;
      emitTape(TAG_STRING, <u64>strOff);
      stackIncCount(depth - 1);
      state = ST_OBJ_COLON;
      continue;
    }

    if (state == ST_OBJ_KEY) {
      if (ch != 0x22) return S2_ERR_SYNTAX;
      const strOff = parseAndStoreString(pos, jsonLen);
      if (strOff < 0) return S2_ERR_STRING;
      emitTape(TAG_STRING, <u64>strOff);
      stackIncCount(depth - 1);
      state = ST_OBJ_COLON;
      continue;
    }

    if (state == ST_OBJ_COLON) {
      if (ch != 0x3A) return S2_ERR_SYNTAX;
      state = ST_VALUE;
      continue;
    }

    if (state == ST_ARR_FIRST) {
      if (ch == 0x5D) { // empty array `[]`
        depth--;
        const openIdx = stackOpenIdx(depth);
        const closeIdx = emitTape(TAG_END_ARR, <u64>openIdx);
        storeTape(openIdx, makeTapeEntry(TAG_START_ARR, <u64>closeIdx));
        state = ST_AFTER_VAL;
        continue;
      }
      // Fall through to ST_VALUE to parse first array element
      stackIncCount(depth - 1);
      state = ST_VALUE;
    } else if (state == ST_VALUE && depth > 0 && stackKind(depth - 1) == CONT_ARR) {
      stackIncCount(depth - 1);
    }

    if (state == ST_VALUE) {
      if (ch == 0x7B) { // '{'
        if (depth >= STACK_CAP) return S2_ERR_DEPTH;
        const openIdx = emitTape(TAG_START_OBJ, 0);
        stackPush(depth, openIdx, CONT_OBJ);
        depth++;
        state = ST_OBJ_FIRST;
      } else if (ch == 0x5B) { // '['
        if (depth >= STACK_CAP) return S2_ERR_DEPTH;
        const openIdx = emitTape(TAG_START_ARR, 0);
        stackPush(depth, openIdx, CONT_ARR);
        depth++;
        state = ST_ARR_FIRST;
      } else if (ch == 0x22) { // '"'
        const strOff = parseAndStoreString(pos, jsonLen);
        if (strOff < 0) return S2_ERR_STRING;
        emitTape(TAG_STRING, <u64>strOff);
        state = ST_AFTER_VAL;
      } else {
        const err = parseAndEmitAtom(pos, jsonLen, ch);
        if (err != S2_OK) return err;
        state = ST_AFTER_VAL;
      }
      continue;
    }

    // state == ST_AFTER_VAL
    if (depth == 0) {
      // Extra tokens after root value completed!
      return S2_ERR_TRAILING;
    }
    const contKind = stackKind(depth - 1);
    if (ch == 0x2C) { // ','
      state = contKind == CONT_OBJ ? ST_OBJ_KEY : ST_VALUE;
    } else if (ch == 0x7D && contKind == CONT_OBJ) { // '}'
      depth--;
      const openIdx = stackOpenIdx(depth);
      const cnt = <u64>stackCount(depth);
      const closeIdx = emitTape(TAG_END_OBJ, <u64>openIdx);
      storeTape(openIdx, makeTapeEntry(TAG_START_OBJ, (<u64>closeIdx) | (cnt << 28)));
      state = ST_AFTER_VAL;
    } else if (ch == 0x5D && contKind == CONT_ARR) { // ']'
      depth--;
      const openIdx = stackOpenIdx(depth);
      const cnt = <u64>stackCount(depth);
      const closeIdx = emitTape(TAG_END_ARR, <u64>openIdx);
      storeTape(openIdx, makeTapeEntry(TAG_START_ARR, (<u64>closeIdx) | (cnt << 28)));
      state = ST_AFTER_VAL;
    } else {
      return S2_ERR_SYNTAX;
    }
  }

  if (depth != 0 || state != ST_AFTER_VAL) {
    return S2_ERR_SYNTAX;
  }

  const endRoot = emitTape(TAG_ROOT, 0);
  storeTape(0, makeTapeEntry(TAG_ROOT, <u64>endRoot));
  return S2_OK;
}
