import {
  wcErr,
  wcReadBytes,
  wcReadF64LE,
  wcReadU8,
  wcReadVarint32,
  wcReadVarint64,
  wcSetErr,
  wcSkipBytes,
  wcWriteBytes,
  wcWriteF64LE,
  wcWriteU8,
  wcWriteVarint32,
  wcWriteVarint64,
  zigzagDecode32,
  zigzagDecode64,
  zigzagEncode32,
  zigzagEncode64
} from "./arena";
import {
  MAX_FIELD_STACK,
  TTYPE_BOOL,
  TTYPE_BYTE,
  TTYPE_DOUBLE,
  TTYPE_I16,
  TTYPE_I32,
  TTYPE_I64,
  TTYPE_LIST,
  TTYPE_MAP,
  TTYPE_SET,
  TTYPE_STOP,
  TTYPE_STRING,
  TTYPE_STRUCT
} from "./protocol";

const COMPACT_PROTOCOL_ID: u8 = 0x82;
const COMPACT_VERSION: u8 = 0x01;
const COMPACT_VERSION_MASK: u8 = 0x1f;
const COMPACT_TYPE_SHIFT: u8 = 5;

const CT_STOP: u8 = 0;
const CT_BOOLEAN_TRUE: u8 = 1;
const CT_BOOLEAN_FALSE: u8 = 2;
const CT_BYTE: u8 = 3;
const CT_I16: u8 = 4;
const CT_I32: u8 = 5;
const CT_I64: u8 = 6;
const CT_DOUBLE: u8 = 7;
const CT_BINARY: u8 = 8;
const CT_LIST: u8 = 9;
const CT_SET: u8 = 10;
const CT_MAP: u8 = 11;
const CT_STRUCT: u8 = 12;

export function ttypeToCompact(t: u8): u8 {
  if (t == TTYPE_STOP) return CT_STOP;
  if (t == TTYPE_BOOL) return CT_BOOLEAN_TRUE;
  if (t == TTYPE_BYTE) return CT_BYTE;
  if (t == TTYPE_I16) return CT_I16;
  if (t == TTYPE_I32) return CT_I32;
  if (t == TTYPE_I64) return CT_I64;
  if (t == TTYPE_DOUBLE) return CT_DOUBLE;
  if (t == TTYPE_STRING) return CT_BINARY;
  if (t == TTYPE_LIST) return CT_LIST;
  if (t == TTYPE_SET) return CT_SET;
  if (t == TTYPE_MAP) return CT_MAP;
  if (t == TTYPE_STRUCT) return CT_STRUCT;
  return 0xff;
}

export function compactToTtype(ct: u8): u8 {
  if (ct == CT_STOP) return TTYPE_STOP;
  if (ct == CT_BOOLEAN_TRUE || ct == CT_BOOLEAN_FALSE) return TTYPE_BOOL;
  if (ct == CT_BYTE) return TTYPE_BYTE;
  if (ct == CT_I16) return TTYPE_I16;
  if (ct == CT_I32) return TTYPE_I32;
  if (ct == CT_I64) return TTYPE_I64;
  if (ct == CT_DOUBLE) return TTYPE_DOUBLE;
  if (ct == CT_BINARY) return TTYPE_STRING;
  if (ct == CT_LIST) return TTYPE_LIST;
  if (ct == CT_SET) return TTYPE_SET;
  if (ct == CT_MAP) return TTYPE_MAP;
  if (ct == CT_STRUCT) return TTYPE_STRUCT;
  return 0xff;
}

export function cmpResetState(ps: usize): void {
  store<u8>(ps + 17, 0);
  store<u8>(ps + 18, 0);
  store<u8>(ps + 19, 0);
  store<i16>(ps + 20, 0);
  store<i16>(ps + 22, 0);
  store<i32>(ps + 24, 0);
}

export function cmpWriteStructBegin(ps: usize): void {
  const top = load<i32>(ps + 24);
  if (top >= MAX_FIELD_STACK) {
    wcSetErr(ps);
    return;
  }
  const last = load<i16>(ps + 22);
  store<i16>(ps + 28 + <usize>(top * 2), last);
  store<i32>(ps + 24, top + 1);
  store<i16>(ps + 22, 0);
}

export function cmpWriteStructEnd(ps: usize): void {
  const top = load<i32>(ps + 24);
  if (top <= 0) {
    wcSetErr(ps);
    return;
  }
  const prevTop = top - 1;
  store<i32>(ps + 24, prevTop);
  store<i16>(ps + 22, load<i16>(ps + 28 + <usize>(prevTop * 2)));
}

export function cmpWriteMessageBegin(ps: usize, namePtr: usize, nameLen: u32, msgType: u8, seqId: i32): void {
  wcWriteU8(ps, COMPACT_PROTOCOL_ID);
  wcWriteU8(ps, (COMPACT_VERSION & COMPACT_VERSION_MASK) | ((msgType << COMPACT_TYPE_SHIFT) & 0xe0));
  wcWriteVarint32(ps, <u32>seqId);
  wcWriteVarint32(ps, nameLen);
  if (nameLen > 0) wcWriteBytes(ps, namePtr, nameLen);
}

export function cmpReadMessageBegin(ps: usize, nameOut: usize, nameCap: u32, outNameLen: usize, outMsgType: usize, outSeqId: usize): bool {
  const pid = wcReadU8(ps);
  const verType = wcReadU8(ps);
  if (wcErr(ps) || pid != COMPACT_PROTOCOL_ID) return false;
  if ((verType & COMPACT_VERSION_MASK) != COMPACT_VERSION) return false;
  const mtype = (verType >>> COMPACT_TYPE_SHIFT) & 0x07;
  const seq = <i32>wcReadVarint32(ps);
  const nlen = wcReadVarint32(ps);
  if (wcErr(ps) || nlen > nameCap) return false;
  if (nlen > 0) wcReadBytes(ps, nameOut, nlen);
  if (wcErr(ps)) return false;
  store<u32>(outNameLen, nlen);
  store<u8>(outMsgType, mtype);
  store<i32>(outSeqId, seq);
  return true;
}

function cmpWriteFieldHeaderInternal(ps: usize, ct: u8, fieldId: i16): void {
  const last = load<i16>(ps + 22);
  const delta = <i32>fieldId - <i32>last;
  if (delta > 0 && delta <= 15) {
    wcWriteU8(ps, <u8>((delta << 4) | <i32>ct));
  } else {
    wcWriteU8(ps, ct);
    wcWriteVarint32(ps, zigzagEncode32(<i32>fieldId));
  }
  store<i16>(ps + 22, fieldId);
}

export function cmpWriteFieldBegin(ps: usize, ttype: u8, fieldId: i16): void {
  if (ttype == TTYPE_BOOL) {
    store<u8>(ps + 17, 1);
    store<i16>(ps + 20, fieldId);
    return;
  }
  const ct = ttypeToCompact(ttype);
  if (ct == 0xff) {
    wcSetErr(ps);
    return;
  }
  cmpWriteFieldHeaderInternal(ps, ct, fieldId);
}

export function cmpWriteFieldStop(ps: usize): void {
  wcWriteU8(ps, CT_STOP);
}

export function cmpWriteBool(ps: usize, v: bool): void {
  if (load<u8>(ps + 17) != 0) {
    store<u8>(ps + 17, 0);
    const fid = load<i16>(ps + 20);
    cmpWriteFieldHeaderInternal(ps, v ? CT_BOOLEAN_TRUE : CT_BOOLEAN_FALSE, fid);
  } else {
    wcWriteU8(ps, v ? CT_BOOLEAN_TRUE : CT_BOOLEAN_FALSE);
  }
}

export function cmpWriteByte(ps: usize, v: i8): void {
  wcWriteU8(ps, <u8>v);
}

export function cmpWriteI16(ps: usize, v: i16): void {
  wcWriteVarint32(ps, zigzagEncode32(<i32>v));
}

export function cmpWriteI32(ps: usize, v: i32): void {
  wcWriteVarint32(ps, zigzagEncode32(v));
}

export function cmpWriteI64(ps: usize, v: i64): void {
  wcWriteVarint64(ps, zigzagEncode64(v));
}

export function cmpWriteDouble(ps: usize, v: f64): void {
  wcWriteF64LE(ps, v);
}

export function cmpWriteBinary(ps: usize, ptr: usize, len: u32): void {
  wcWriteVarint32(ps, len);
  if (len > 0) wcWriteBytes(ps, ptr, len);
}

export function cmpWriteListBegin(ps: usize, elemType: u8, size: u32): void {
  const ct = ttypeToCompact(elemType);
  if (ct == 0xff) {
    wcSetErr(ps);
    return;
  }
  if (size <= 14) {
    wcWriteU8(ps, <u8>((size << 4) | <u32>ct));
  } else {
    wcWriteU8(ps, 0xf0 | ct);
    wcWriteVarint32(ps, size);
  }
}

export function cmpWriteMapBegin(ps: usize, keyType: u8, valType: u8, size: u32): void {
  if (size == 0) {
    wcWriteU8(ps, 0);
    return;
  }
  const kt = ttypeToCompact(keyType);
  const vt = ttypeToCompact(valType);
  if (kt == 0xff || vt == 0xff) {
    wcSetErr(ps);
    return;
  }
  wcWriteVarint32(ps, size);
  wcWriteU8(ps, (kt << 4) | vt);
}

export function cmpReadStructBegin(ps: usize): void {
  cmpWriteStructBegin(ps);
}

export function cmpReadStructEnd(ps: usize): void {
  cmpWriteStructEnd(ps);
}

export function cmpReadFieldBegin(ps: usize, outType: usize, outId: usize): bool {
  const b = wcReadU8(ps);
  if (wcErr(ps)) return false;
  if (b == CT_STOP) {
    store<u8>(outType, TTYPE_STOP);
    store<i16>(outId, 0);
    return true;
  }
  const delta = (b >>> 4) & 0x0f;
  const ct = b & 0x0f;
  let fid: i16 = 0;
  if (delta == 0) {
    fid = <i16>zigzagDecode32(wcReadVarint32(ps));
  } else {
    fid = <i16>(<i32>load<i16>(ps + 22) + <i32>delta);
  }
  if (wcErr(ps)) return false;
  store<i16>(ps + 22, fid);

  if (ct == CT_BOOLEAN_TRUE || ct == CT_BOOLEAN_FALSE) {
    store<u8>(ps + 18, 1);
    store<u8>(ps + 19, ct == CT_BOOLEAN_TRUE ? 1 : 0);
  }
  const tt = compactToTtype(ct);
  if (tt == 0xff) return false;
  store<u8>(outType, tt);
  store<i16>(outId, fid);
  return true;
}

export function cmpReadBool(ps: usize): bool {
  if (load<u8>(ps + 18) != 0) {
    store<u8>(ps + 18, 0);
    return load<u8>(ps + 19) != 0;
  }
  return wcReadU8(ps) == CT_BOOLEAN_TRUE;
}

export function cmpReadI16(ps: usize): i16 {
  return <i16>zigzagDecode32(wcReadVarint32(ps));
}

export function cmpReadI32(ps: usize): i32 {
  return zigzagDecode32(wcReadVarint32(ps));
}

export function cmpReadI64(ps: usize): i64 {
  return zigzagDecode64(wcReadVarint64(ps));
}

export function cmpReadDouble(ps: usize): f64 {
  return wcReadF64LE(ps);
}

export function cmpReadBinary(ps: usize, dst: usize, cap: u32): i32 {
  const len = wcReadVarint32(ps);
  if (wcErr(ps) || len > cap) {
    wcSetErr(ps);
    return -1;
  }
  if (len > 0) wcReadBytes(ps, dst, len);
  return wcErr(ps) ? -1 : <i32>len;
}

export function cmpReadListBegin(ps: usize, outElemType: usize, outSize: usize): bool {
  const h = wcReadU8(ps);
  if (wcErr(ps)) return false;
  let sz: u32 = (h >>> 4) & 0x0f;
  if (sz == 15) {
    sz = wcReadVarint32(ps);
    if (wcErr(ps)) return false;
  }
  const tt = compactToTtype(h & 0x0f);
  if (tt == 0xff) return false;
  store<u8>(outElemType, tt);
  store<u32>(outSize, sz);
  return true;
}

export function cmpReadMapBegin(ps: usize, outKeyType: usize, outValType: usize, outSize: usize): bool {
  const sz = wcReadVarint32(ps);
  if (wcErr(ps)) return false;
  if (sz == 0) {
    store<u8>(outKeyType, TTYPE_STOP);
    store<u8>(outValType, TTYPE_STOP);
    store<u32>(outSize, 0);
    return true;
  }
  const kv = wcReadU8(ps);
  if (wcErr(ps)) return false;
  const kt = compactToTtype((kv >>> 4) & 0x0f);
  const vt = compactToTtype(kv & 0x0f);
  if (kt == 0xff || vt == 0xff) return false;
  store<u8>(outKeyType, kt);
  store<u8>(outValType, vt);
  store<u32>(outSize, sz);
  return true;
}

export function cmpSkip(ps: usize, ttype: u8, depth: i32): bool {
  if (depth >= MAX_FIELD_STACK || wcErr(ps)) return false;

  if (ttype == TTYPE_BOOL) {
    if (load<u8>(ps + 18) != 0) {
      store<u8>(ps + 18, 0);
      return true;
    }
    wcSkipBytes(ps, 1);
    return !wcErr(ps);
  }
  if (ttype == TTYPE_BYTE) {
    wcSkipBytes(ps, 1);
    return !wcErr(ps);
  }
  if (ttype == TTYPE_I16 || ttype == TTYPE_I32) {
    wcReadVarint32(ps);
    return !wcErr(ps);
  }
  if (ttype == TTYPE_I64) {
    wcReadVarint64(ps);
    return !wcErr(ps);
  }
  if (ttype == TTYPE_DOUBLE) {
    wcSkipBytes(ps, 8);
    return !wcErr(ps);
  }
  if (ttype == TTYPE_STRING) {
    const slen = wcReadVarint32(ps);
    if (wcErr(ps)) return false;
    wcSkipBytes(ps, slen);
    return !wcErr(ps);
  }
  if (ttype == TTYPE_STRUCT) {
    cmpReadStructBegin(ps);
    const ftPtr = memory.data(4);
    const fidPtr = memory.data(4);
    while (true) {
      if (!cmpReadFieldBegin(ps, ftPtr, fidPtr)) return false;
      const ft = load<u8>(ftPtr);
      if (ft == TTYPE_STOP) break;
      if (!cmpSkip(ps, ft, depth + 1)) return false;
    }
    cmpReadStructEnd(ps);
    return !wcErr(ps);
  }
  if (ttype == TTYPE_LIST || ttype == TTYPE_SET) {
    const etPtr = memory.data(4);
    const szPtr = memory.data(4);
    if (!cmpReadListBegin(ps, etPtr, szPtr)) return false;
    const et = load<u8>(etPtr);
    const sz = load<u32>(szPtr);
    if (sz > 65536) return false;
    for (let i: u32 = 0; i < sz; i++) {
      if (!cmpSkip(ps, et, depth + 1)) return false;
    }
    return true;
  }
  if (ttype == TTYPE_MAP) {
    const ktPtr = memory.data(4);
    const vtPtr = memory.data(4);
    const szPtr = memory.data(4);
    if (!cmpReadMapBegin(ps, ktPtr, vtPtr, szPtr)) return false;
    const kt = load<u8>(ktPtr);
    const vt = load<u8>(vtPtr);
    const sz = load<u32>(szPtr);
    if (sz > 65536) return false;
    for (let i: u32 = 0; i < sz; i++) {
      if (!cmpSkip(ps, kt, depth + 1)) return false;
      if (!cmpSkip(ps, vt, depth + 1)) return false;
    }
    return true;
  }
  return false;
}
