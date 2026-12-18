import {
  wcErr,
  wcReadBytes,
  wcReadF64BE,
  wcReadI16BE,
  wcReadI32BE,
  wcReadI64BE,
  wcReadU8,
  wcSetErr,
  wcSkipBytes,
  wcWriteBytes,
  wcWriteF64BE,
  wcWriteI16BE,
  wcWriteI32BE,
  wcWriteI64BE,
  wcWriteU8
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

const BINARY_VERSION_MASK: u32 = 0xffff0000;
const BINARY_VERSION_1: u32 = 0x80010000;

export function binWriteMessageBegin(ps: usize, namePtr: usize, nameLen: u32, msgType: u8, seqId: i32): void {
  const version: i32 = <i32>(BINARY_VERSION_1 | <u32>msgType);
  wcWriteI32BE(ps, version);
  wcWriteI32BE(ps, <i32>nameLen);
  wcWriteBytes(ps, namePtr, nameLen);
  wcWriteI32BE(ps, seqId);
}

export function binReadMessageBegin(ps: usize, nameOut: usize, nameCap: u32, outNameLen: usize, outMsgType: usize, outSeqId: usize): bool {
  const sz = wcReadI32BE(ps);
  if (wcErr(ps)) return false;
  let nlen: u32 = 0;
  let mtype: u8 = 0;
  if (sz < 0) {
    const ver = (<u32>sz) & BINARY_VERSION_MASK;
    if (ver != BINARY_VERSION_1) return false;
    mtype = <u8>((<u32>sz) & 0xff);
    nlen = <u32>wcReadI32BE(ps);
  } else {
    nlen = <u32>sz;
    mtype = wcReadU8(ps);
  }
  if (wcErr(ps) || nlen > nameCap) return false;
  wcReadBytes(ps, nameOut, nlen);
  const seq = wcReadI32BE(ps);
  if (wcErr(ps)) return false;
  store<u32>(outNameLen, nlen);
  store<u8>(outMsgType, mtype);
  store<i32>(outSeqId, seq);
  return true;
}

export function binWriteFieldBegin(ps: usize, ttype: u8, fieldId: i16): void {
  wcWriteU8(ps, ttype);
  wcWriteI16BE(ps, fieldId);
}

export function binWriteFieldStop(ps: usize): void {
  wcWriteU8(ps, TTYPE_STOP);
}

export function binWriteBool(ps: usize, v: bool): void {
  wcWriteU8(ps, v ? 1 : 0);
}

export function binWriteByte(ps: usize, v: i8): void {
  wcWriteU8(ps, <u8>v);
}

export function binWriteI16(ps: usize, v: i16): void {
  wcWriteI16BE(ps, v);
}

export function binWriteI32(ps: usize, v: i32): void {
  wcWriteI32BE(ps, v);
}

export function binWriteI64(ps: usize, v: i64): void {
  wcWriteI64BE(ps, v);
}

export function binWriteDouble(ps: usize, v: f64): void {
  wcWriteF64BE(ps, v);
}

export function binWriteBinary(ps: usize, ptr: usize, len: u32): void {
  wcWriteI32BE(ps, <i32>len);
  if (len > 0) wcWriteBytes(ps, ptr, len);
}

export function binWriteListBegin(ps: usize, elemType: u8, size: u32): void {
  wcWriteU8(ps, elemType);
  wcWriteI32BE(ps, <i32>size);
}

export function binWriteMapBegin(ps: usize, keyType: u8, valType: u8, size: u32): void {
  wcWriteU8(ps, keyType);
  wcWriteU8(ps, valType);
  wcWriteI32BE(ps, <i32>size);
}

export function binReadFieldBegin(ps: usize, outType: usize, outId: usize): bool {
  const t = wcReadU8(ps);
  if (wcErr(ps)) return false;
  store<u8>(outType, t);
  if (t == TTYPE_STOP) {
    store<i16>(outId, 0);
    return true;
  }
  const fid = wcReadI16BE(ps);
  if (wcErr(ps)) return false;
  store<i16>(outId, fid);
  return true;
}

export function binReadBool(ps: usize): bool {
  return wcReadU8(ps) != 0;
}

export function binReadBinary(ps: usize, dst: usize, cap: u32): i32 {
  const len = wcReadI32BE(ps);
  if (wcErr(ps) || len < 0 || <u32>len > cap) {
    wcSetErr(ps);
    return -1;
  }
  if (len > 0) wcReadBytes(ps, dst, <u32>len);
  return wcErr(ps) ? -1 : len;
}

export function binReadListBegin(ps: usize, outElemType: usize, outSize: usize): bool {
  const et = wcReadU8(ps);
  const sz = wcReadI32BE(ps);
  if (wcErr(ps) || sz < 0) return false;
  store<u8>(outElemType, et);
  store<u32>(outSize, <u32>sz);
  return true;
}

export function binReadMapBegin(ps: usize, outKeyType: usize, outValType: usize, outSize: usize): bool {
  const kt = wcReadU8(ps);
  const vt = wcReadU8(ps);
  const sz = wcReadI32BE(ps);
  if (wcErr(ps) || sz < 0) return false;
  store<u8>(outKeyType, kt);
  store<u8>(outValType, vt);
  store<u32>(outSize, <u32>sz);
  return true;
}

export function binSkip(ps: usize, ttype: u8, depth: i32): bool {
  if (depth >= MAX_FIELD_STACK || wcErr(ps)) return false;

  if (ttype == TTYPE_BOOL || ttype == TTYPE_BYTE) {
    wcSkipBytes(ps, 1);
    return !wcErr(ps);
  }
  if (ttype == TTYPE_I16) {
    wcSkipBytes(ps, 2);
    return !wcErr(ps);
  }
  if (ttype == TTYPE_I32) {
    wcSkipBytes(ps, 4);
    return !wcErr(ps);
  }
  if (ttype == TTYPE_I64 || ttype == TTYPE_DOUBLE) {
    wcSkipBytes(ps, 8);
    return !wcErr(ps);
  }
  if (ttype == TTYPE_STRING) {
    const slen = wcReadI32BE(ps);
    if (wcErr(ps) || slen < 0) return false;
    wcSkipBytes(ps, <u32>slen);
    return !wcErr(ps);
  }
  if (ttype == TTYPE_STRUCT) {
    while (true) {
      const ft = wcReadU8(ps);
      if (wcErr(ps)) return false;
      if (ft == TTYPE_STOP) break;
      wcSkipBytes(ps, 2);
      if (wcErr(ps)) return false;
      if (!binSkip(ps, ft, depth + 1)) return false;
    }
    return true;
  }
  if (ttype == TTYPE_LIST || ttype == TTYPE_SET) {
    const et = wcReadU8(ps);
    const sz = wcReadI32BE(ps);
    if (wcErr(ps) || sz < 0 || sz > 65536) return false;
    for (let i: i32 = 0; i < sz; i++) {
      if (!binSkip(ps, et, depth + 1)) return false;
    }
    return true;
  }
  if (ttype == TTYPE_MAP) {
    const kt = wcReadU8(ps);
    const vt = wcReadU8(ps);
    const sz = wcReadI32BE(ps);
    if (wcErr(ps) || sz < 0 || sz > 65536) return false;
    for (let i: i32 = 0; i < sz; i++) {
      if (!binSkip(ps, kt, depth + 1)) return false;
      if (!binSkip(ps, vt, depth + 1)) return false;
    }
    return true;
  }
  return false;
}
