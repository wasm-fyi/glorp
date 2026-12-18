import {
  wcErr,
  wcReadF64BE,
  wcReadI16BE,
  wcReadI32BE,
  wcReadI64BE,
  wcReadU8,
  wcSetErr
} from "./arena";
import {
  binReadBinary,
  binReadBool,
  binReadFieldBegin,
  binReadListBegin,
  binReadMapBegin,
  binReadMessageBegin,
  binSkip,
  binWriteBinary,
  binWriteBool,
  binWriteByte,
  binWriteDouble,
  binWriteFieldBegin,
  binWriteFieldStop,
  binWriteI16,
  binWriteI32,
  binWriteI64,
  binWriteListBegin,
  binWriteMapBegin,
  binWriteMessageBegin
} from "./binary_proto";
import {
  cmpReadBinary,
  cmpReadBool,
  cmpReadFieldBegin,
  cmpReadI16,
  cmpReadI32,
  cmpReadI64,
  cmpReadDouble,
  cmpReadListBegin,
  cmpReadMapBegin,
  cmpReadMessageBegin,
  cmpReadStructBegin,
  cmpReadStructEnd,
  cmpResetState,
  cmpSkip,
  cmpWriteBinary,
  cmpWriteBool,
  cmpWriteByte,
  cmpWriteDouble,
  cmpWriteFieldBegin,
  cmpWriteFieldStop,
  cmpWriteI16,
  cmpWriteI32,
  cmpWriteI64,
  cmpWriteListBegin,
  cmpWriteMapBegin,
  cmpWriteMessageBegin,
  cmpWriteStructBegin,
  cmpWriteStructEnd
} from "./compact_proto";
import {
  PROTO_BINARY,
  PROTO_COMPACT,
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

// Unified protocol dispatch helpers (Binary vs Compact)

@inline
function protoKind(ps: usize): u8 {
  return load<u8>(ps + 16);
}

function pWriteMessageBegin(ps: usize, namePtr: usize, nameLen: u32, mtype: u8, seqId: i32): void {
  if (protoKind(ps) == PROTO_BINARY) {
    binWriteMessageBegin(ps, namePtr, nameLen, mtype, seqId);
  } else {
    cmpWriteMessageBegin(ps, namePtr, nameLen, mtype, seqId);
  }
}

function pWriteStructBegin(ps: usize): void {
  if (protoKind(ps) == PROTO_COMPACT) cmpWriteStructBegin(ps);
}

function pWriteStructEnd(ps: usize): void {
  if (protoKind(ps) == PROTO_COMPACT) cmpWriteStructEnd(ps);
}

function pWriteFieldBegin(ps: usize, tt: u8, fid: i16): void {
  if (protoKind(ps) == PROTO_BINARY) binWriteFieldBegin(ps, tt, fid);
  else cmpWriteFieldBegin(ps, tt, fid);
}

function pWriteFieldStop(ps: usize): void {
  if (protoKind(ps) == PROTO_BINARY) binWriteFieldStop(ps);
  else cmpWriteFieldStop(ps);
}

function pWriteBool(ps: usize, v: bool): void {
  if (protoKind(ps) == PROTO_BINARY) binWriteBool(ps, v);
  else cmpWriteBool(ps, v);
}

function pWriteByte(ps: usize, v: i8): void {
  if (protoKind(ps) == PROTO_BINARY) binWriteByte(ps, v);
  else cmpWriteByte(ps, v);
}

function pWriteI16(ps: usize, v: i16): void {
  if (protoKind(ps) == PROTO_BINARY) binWriteI16(ps, v);
  else cmpWriteI16(ps, v);
}

function pWriteI32(ps: usize, v: i32): void {
  if (protoKind(ps) == PROTO_BINARY) binWriteI32(ps, v);
  else cmpWriteI32(ps, v);
}

function pWriteI64(ps: usize, v: i64): void {
  if (protoKind(ps) == PROTO_BINARY) binWriteI64(ps, v);
  else cmpWriteI64(ps, v);
}

function pWriteDouble(ps: usize, v: f64): void {
  if (protoKind(ps) == PROTO_BINARY) binWriteDouble(ps, v);
  else cmpWriteDouble(ps, v);
}

function pWriteBinary(ps: usize, ptr: usize, len: u32): void {
  if (protoKind(ps) == PROTO_BINARY) binWriteBinary(ps, ptr, len);
  else cmpWriteBinary(ps, ptr, len);
}

function pWriteListBegin(ps: usize, et: u8, sz: u32): void {
  if (protoKind(ps) == PROTO_BINARY) binWriteListBegin(ps, et, sz);
  else cmpWriteListBegin(ps, et, sz);
}

function pWriteMapBegin(ps: usize, kt: u8, vt: u8, sz: u32): void {
  if (protoKind(ps) == PROTO_BINARY) binWriteMapBegin(ps, kt, vt, sz);
  else cmpWriteMapBegin(ps, kt, vt, sz);
}

function pReadMessageBegin(ps: usize, nameOut: usize, cap: u32, outLen: usize, outType: usize, outSeq: usize): bool {
  if (protoKind(ps) == PROTO_BINARY) return binReadMessageBegin(ps, nameOut, cap, outLen, outType, outSeq);
  return cmpReadMessageBegin(ps, nameOut, cap, outLen, outType, outSeq);
}

function pReadStructBegin(ps: usize): void {
  if (protoKind(ps) == PROTO_COMPACT) cmpReadStructBegin(ps);
}

function pReadStructEnd(ps: usize): void {
  if (protoKind(ps) == PROTO_COMPACT) cmpReadStructEnd(ps);
}

function pReadFieldBegin(ps: usize, outType: usize, outId: usize): bool {
  if (protoKind(ps) == PROTO_BINARY) return binReadFieldBegin(ps, outType, outId);
  return cmpReadFieldBegin(ps, outType, outId);
}

function pReadBool(ps: usize): bool {
  if (protoKind(ps) == PROTO_BINARY) return binReadBool(ps);
  return cmpReadBool(ps);
}

function pReadByte(ps: usize): i8 {
  return <i8>wcReadU8(ps);
}

function pReadI16(ps: usize): i16 {
  if (protoKind(ps) == PROTO_BINARY) return wcReadI16BE(ps);
  return cmpReadI16(ps);
}

function pReadI32(ps: usize): i32 {
  if (protoKind(ps) == PROTO_BINARY) return wcReadI32BE(ps);
  return cmpReadI32(ps);
}

function pReadI64(ps: usize): i64 {
  if (protoKind(ps) == PROTO_BINARY) return wcReadI64BE(ps);
  return cmpReadI64(ps);
}

function pReadDouble(ps: usize): f64 {
  if (protoKind(ps) == PROTO_BINARY) return wcReadF64BE(ps);
  return cmpReadDouble(ps);
}

function pReadBinary(ps: usize, dst: usize, cap: u32): i32 {
  if (protoKind(ps) == PROTO_BINARY) return binReadBinary(ps, dst, cap);
  return cmpReadBinary(ps, dst, cap);
}

function pReadListBegin(ps: usize, outEt: usize, outSz: usize): bool {
  if (protoKind(ps) == PROTO_BINARY) return binReadListBegin(ps, outEt, outSz);
  return cmpReadListBegin(ps, outEt, outSz);
}

function pReadMapBegin(ps: usize, outKt: usize, outVt: usize, outSz: usize): bool {
  if (protoKind(ps) == PROTO_BINARY) return binReadMapBegin(ps, outKt, outVt, outSz);
  return cmpReadMapBegin(ps, outKt, outVt, outSz);
}

function pSkip(ps: usize, tt: u8): bool {
  if (protoKind(ps) == PROTO_BINARY) return binSkip(ps, tt, 0);
  return cmpSkip(ps, tt, 0);
}

// RPC Telemetry Batch Data Model (allocated inside fixed scratch buffers)
// TagKV: { key[24], keyLen(u8), vtype(u8: 0=str,1=i64,2=bool,3=double), strVal[32], strLen(u8), iVal(i64), bVal(u8), dVal(f64) } = 80 bytes
// SpanLog: { timestamp(i64), level(i16), tagCount(u8), pad(5), tags[4]*80 } = 336 bytes
// Span: { traceIdHi(i64), traceIdLo(i64), spanId(i64), parentSpanId(i64), startTime(i64), durationUs(i64), flags(i32), opLen(u8), sampled(u8), pad(2), opName[32], tagCount(u8), logCount(u8), pad2(6), tags[6]*80, logs[2]*336 } = 1248 bytes
// ProcessMeta: { serviceLen(u8), pad(3), serviceName[32], hostId(i32), shardIds[6](i32), shardCount(u8), pad2(3), tagCount(u8), pad3(7), tags[4]*80 } = 400 bytes
// MetricBucket: { nameLen(u8), pad(7), name[24], count(i64), p99(f64), active(u8), pad2(7) } = 56 bytes
// TraceBatch: { seqId(i32), rpcType(u8), pad(3), epochMs(i64), process(400), spanCount(u8), bucketCount(u8), shardSetCount(u8), pad2(5), spans[6]*1248, buckets[4]*56, shardSet[8](i64), extraFlags(i32), isDryRun(u8), hasAuditNote(u8), pad3(2), auditNote[48] }

export const TAG_SIZE: usize = 80;
export const LOG_SIZE: usize = 336;
export const SPAN_SIZE: usize = 1248;
export const PROC_SIZE: usize = 400;
export const BUCKET_SIZE: usize = 56;
export const BATCH_SIZE: usize = 8304;

const SCRATCH_STR: usize = memory.data(256);
const TMP_FT: usize = memory.data(4);
const TMP_FID: usize = memory.data(4);
const TMP_ET: usize = memory.data(4);
const TMP_SZ: usize = memory.data(4);
const TMP_KT: usize = memory.data(4);
const TMP_VT: usize = memory.data(4);
const TMP_NLEN: usize = memory.data(4);
const TMP_MTYPE: usize = memory.data(4);
const TMP_SEQ: usize = memory.data(4);
const RPC_NAME_PTR: usize = memory.data<u8>([
  0x73, 0x75, 0x62, 0x6d, 0x69, 0x74, 0x54, 0x72, 0x61, 0x63, 0x65, 0x42, 0x61, 0x74, 0x63, 0x68
]); // "submitTraceBatch" (16 bytes)

function writeTag(ps: usize, tagPtr: usize): void {
  pWriteStructBegin(ps);
  const klen = <u32>load<u8>(tagPtr + 24);
  pWriteFieldBegin(ps, TTYPE_STRING, 1);
  pWriteBinary(ps, tagPtr + 0, klen);

  const vt = load<u8>(tagPtr + 25);
  pWriteFieldBegin(ps, TTYPE_BYTE, 2);
  pWriteByte(ps, <i8>vt);

  if (vt == 0) {
    pWriteFieldBegin(ps, TTYPE_STRING, 3);
    pWriteBinary(ps, tagPtr + 26, <u32>load<u8>(tagPtr + 58));
  } else if (vt == 1) {
    pWriteFieldBegin(ps, TTYPE_I64, 4);
    pWriteI64(ps, load<i64>(tagPtr + 64));
  } else if (vt == 2) {
    pWriteFieldBegin(ps, TTYPE_BOOL, 5);
    pWriteBool(ps, load<u8>(tagPtr + 72) != 0);
  } else {
    pWriteFieldBegin(ps, TTYPE_DOUBLE, 6);
    pWriteDouble(ps, load<f64>(tagPtr + 72));
  }

  pWriteFieldStop(ps);
  pWriteStructEnd(ps);
}

function readTag(ps: usize, tagPtr: usize): bool {
  for (let i: usize = 0; i < TAG_SIZE; i++) store<u8>(tagPtr + i, 0);
  pReadStructBegin(ps);
  while (true) {
    if (!pReadFieldBegin(ps, TMP_FT, TMP_FID)) return false;
    const ft = load<u8>(TMP_FT);
    if (ft == TTYPE_STOP) break;
    const fid = load<i16>(TMP_FID);

    if (fid == 1 && ft == TTYPE_STRING) {
      const n = pReadBinary(ps, tagPtr + 0, 24);
      if (n < 0) return false;
      store<u8>(tagPtr + 24, <u8>n);
    } else if (fid == 2 && ft == TTYPE_BYTE) {
      store<u8>(tagPtr + 25, <u8>pReadByte(ps));
    } else if (fid == 3 && ft == TTYPE_STRING) {
      const n = pReadBinary(ps, tagPtr + 26, 32);
      if (n < 0) return false;
      store<u8>(tagPtr + 58, <u8>n);
    } else if (fid == 4 && ft == TTYPE_I64) {
      store<i64>(tagPtr + 64, pReadI64(ps));
    } else if (fid == 5 && ft == TTYPE_BOOL) {
      store<u8>(tagPtr + 72, pReadBool(ps) ? 1 : 0);
    } else if (fid == 6 && ft == TTYPE_DOUBLE) {
      store<f64>(tagPtr + 72, pReadDouble(ps));
    } else {
      if (!pSkip(ps, ft)) return false;
    }
  }
  pReadStructEnd(ps);
  return !wcErr(ps);
}

function writeSpanLog(ps: usize, logPtr: usize): void {
  pWriteStructBegin(ps);
  pWriteFieldBegin(ps, TTYPE_I64, 1);
  pWriteI64(ps, load<i64>(logPtr + 0));
  pWriteFieldBegin(ps, TTYPE_I16, 2);
  pWriteI16(ps, load<i16>(logPtr + 8));

  const tcnt = <u32>load<u8>(logPtr + 10);
  pWriteFieldBegin(ps, TTYPE_LIST, 3);
  pWriteListBegin(ps, TTYPE_STRUCT, tcnt);
  for (let i: u32 = 0; i < tcnt; i++) {
    writeTag(ps, logPtr + 16 + <usize>i * TAG_SIZE);
  }
  pWriteFieldStop(ps);
  pWriteStructEnd(ps);
}

function readSpanLog(ps: usize, logPtr: usize): bool {
  for (let i: usize = 0; i < LOG_SIZE; i++) store<u8>(logPtr + i, 0);
  pReadStructBegin(ps);
  while (true) {
    if (!pReadFieldBegin(ps, TMP_FT, TMP_FID)) return false;
    const ft = load<u8>(TMP_FT);
    if (ft == TTYPE_STOP) break;
    const fid = load<i16>(TMP_FID);
    if (fid == 1 && ft == TTYPE_I64) {
      store<i64>(logPtr + 0, pReadI64(ps));
    } else if (fid == 2 && ft == TTYPE_I16) {
      store<i16>(logPtr + 8, pReadI16(ps));
    } else if (fid == 3 && ft == TTYPE_LIST) {
      if (!pReadListBegin(ps, TMP_ET, TMP_SZ)) return false;
      const sz = load<u32>(TMP_SZ);
      if (load<u8>(TMP_ET) != TTYPE_STRUCT || sz > 4) return false;
      store<u8>(logPtr + 10, <u8>sz);
      for (let i: u32 = 0; i < sz; i++) {
        if (!readTag(ps, logPtr + 16 + <usize>i * TAG_SIZE)) return false;
      }
    } else {
      if (!pSkip(ps, ft)) return false;
    }
  }
  pReadStructEnd(ps);
  return !wcErr(ps);
}

function writeSpan(ps: usize, spPtr: usize): void {
  pWriteStructBegin(ps);
  pWriteFieldBegin(ps, TTYPE_I64, 1); pWriteI64(ps, load<i64>(spPtr + 0));
  pWriteFieldBegin(ps, TTYPE_I64, 2); pWriteI64(ps, load<i64>(spPtr + 8));
  pWriteFieldBegin(ps, TTYPE_I64, 3); pWriteI64(ps, load<i64>(spPtr + 16));
  pWriteFieldBegin(ps, TTYPE_I64, 4); pWriteI64(ps, load<i64>(spPtr + 24));
  pWriteFieldBegin(ps, TTYPE_I64, 5); pWriteI64(ps, load<i64>(spPtr + 32));
  pWriteFieldBegin(ps, TTYPE_I64, 6); pWriteI64(ps, load<i64>(spPtr + 40));
  pWriteFieldBegin(ps, TTYPE_I32, 7); pWriteI32(ps, load<i32>(spPtr + 48));
  pWriteFieldBegin(ps, TTYPE_STRING, 8); pWriteBinary(ps, spPtr + 56, <u32>load<u8>(spPtr + 52));
  pWriteFieldBegin(ps, TTYPE_BOOL, 9); pWriteBool(ps, load<u8>(spPtr + 53) != 0);

  const tcnt = <u32>load<u8>(spPtr + 88);
  pWriteFieldBegin(ps, TTYPE_LIST, 10);
  pWriteListBegin(ps, TTYPE_STRUCT, tcnt);
  for (let i: u32 = 0; i < tcnt; i++) {
    writeTag(ps, spPtr + 96 + <usize>i * TAG_SIZE);
  }

  // Test large field ID delta (> 15) on field 25!
  const lcnt = <u32>load<u8>(spPtr + 89);
  pWriteFieldBegin(ps, TTYPE_LIST, 25);
  pWriteListBegin(ps, TTYPE_STRUCT, lcnt);
  for (let i: u32 = 0; i < lcnt; i++) {
    writeSpanLog(ps, spPtr + 576 + <usize>i * LOG_SIZE);
  }

  pWriteFieldStop(ps);
  pWriteStructEnd(ps);
}

function readSpan(ps: usize, spPtr: usize): bool {
  for (let i: usize = 0; i < SPAN_SIZE; i++) store<u8>(spPtr + i, 0);
  pReadStructBegin(ps);
  while (true) {
    if (!pReadFieldBegin(ps, TMP_FT, TMP_FID)) return false;
    const ft = load<u8>(TMP_FT);
    if (ft == TTYPE_STOP) break;
    const fid = load<i16>(TMP_FID);

    if (fid == 1 && ft == TTYPE_I64) store<i64>(spPtr + 0, pReadI64(ps));
    else if (fid == 2 && ft == TTYPE_I64) store<i64>(spPtr + 8, pReadI64(ps));
    else if (fid == 3 && ft == TTYPE_I64) store<i64>(spPtr + 16, pReadI64(ps));
    else if (fid == 4 && ft == TTYPE_I64) store<i64>(spPtr + 24, pReadI64(ps));
    else if (fid == 5 && ft == TTYPE_I64) store<i64>(spPtr + 32, pReadI64(ps));
    else if (fid == 6 && ft == TTYPE_I64) store<i64>(spPtr + 40, pReadI64(ps));
    else if (fid == 7 && ft == TTYPE_I32) store<i32>(spPtr + 48, pReadI32(ps));
    else if (fid == 8 && ft == TTYPE_STRING) {
      const n = pReadBinary(ps, spPtr + 56, 32);
      if (n < 0) return false;
      store<u8>(spPtr + 52, <u8>n);
    } else if (fid == 9 && ft == TTYPE_BOOL) {
      store<u8>(spPtr + 53, pReadBool(ps) ? 1 : 0);
    } else if (fid == 10 && ft == TTYPE_LIST) {
      if (!pReadListBegin(ps, TMP_ET, TMP_SZ)) return false;
      const sz = load<u32>(TMP_SZ);
      if (load<u8>(TMP_ET) != TTYPE_STRUCT || sz > 6) return false;
      store<u8>(spPtr + 88, <u8>sz);
      for (let i: u32 = 0; i < sz; i++) {
        if (!readTag(ps, spPtr + 96 + <usize>i * TAG_SIZE)) return false;
      }
    } else if (fid == 25 && ft == TTYPE_LIST) {
      if (!pReadListBegin(ps, TMP_ET, TMP_SZ)) return false;
      const sz = load<u32>(TMP_SZ);
      if (load<u8>(TMP_ET) != TTYPE_STRUCT || sz > 2) return false;
      store<u8>(spPtr + 89, <u8>sz);
      for (let i: u32 = 0; i < sz; i++) {
        if (!readSpanLog(ps, spPtr + 576 + <usize>i * LOG_SIZE)) return false;
      }
    } else {
      if (!pSkip(ps, ft)) return false;
    }
  }
  pReadStructEnd(ps);
  return !wcErr(ps);
}

export function encodeTraceBatch(ps: usize, proto: u8, batchPtr: usize): bool {
  store<u8>(ps + 16, proto);
  if (proto == PROTO_COMPACT) cmpResetState(ps);

  const seqId = load<i32>(batchPtr + 0);
  const rpcType = load<u8>(batchPtr + 4);
  pWriteMessageBegin(ps, RPC_NAME_PTR, 16, rpcType, seqId);
  pWriteStructBegin(ps);

  // Field 1: epochMs (i64)
  pWriteFieldBegin(ps, TTYPE_I64, 1);
  pWriteI64(ps, load<i64>(batchPtr + 8));

  // Field 2: process (ProcessMeta struct)
  const procPtr = batchPtr + 16;
  pWriteFieldBegin(ps, TTYPE_STRUCT, 2);
  pWriteStructBegin(ps);
  pWriteFieldBegin(ps, TTYPE_STRING, 1);
  pWriteBinary(ps, procPtr + 4, <u32>load<u8>(procPtr + 0));
  pWriteFieldBegin(ps, TTYPE_I32, 2);
  pWriteI32(ps, load<i32>(procPtr + 36));
  const scnt = <u32>load<u8>(procPtr + 64);
  pWriteFieldBegin(ps, TTYPE_LIST, 3);
  pWriteListBegin(ps, TTYPE_I32, scnt);
  for (let i: u32 = 0; i < scnt; i++) {
    pWriteI32(ps, load<i32>(procPtr + 40 + <usize>(i * 4)));
  }
  const ptcnt = <u32>load<u8>(procPtr + 68);
  pWriteFieldBegin(ps, TTYPE_LIST, 4);
  pWriteListBegin(ps, TTYPE_STRUCT, ptcnt);
  for (let i: u32 = 0; i < ptcnt; i++) {
    writeTag(ps, procPtr + 76 + <usize>i * TAG_SIZE);
  }
  pWriteFieldStop(ps);
  pWriteStructEnd(ps);

  // Field 3: spans (List<Span>)
  const spanCnt = <u32>load<u8>(batchPtr + 416);
  pWriteFieldBegin(ps, TTYPE_LIST, 3);
  pWriteListBegin(ps, TTYPE_STRUCT, spanCnt);
  for (let i: u32 = 0; i < spanCnt; i++) {
    writeSpan(ps, batchPtr + 424 + <usize>i * SPAN_SIZE);
  }

  // Field 4: metrics (Map<string, MetricBucket>)
  const bcnt = <u32>load<u8>(batchPtr + 417);
  pWriteFieldBegin(ps, TTYPE_MAP, 4);
  pWriteMapBegin(ps, TTYPE_STRING, TTYPE_STRUCT, bcnt);
  for (let i: u32 = 0; i < bcnt; i++) {
    const bp = batchPtr + 7912 + <usize>i * BUCKET_SIZE;
    pWriteBinary(ps, bp + 8, <u32>load<u8>(bp + 0));
    pWriteStructBegin(ps);
    pWriteFieldBegin(ps, TTYPE_I64, 1); pWriteI64(ps, load<i64>(bp + 32));
    pWriteFieldBegin(ps, TTYPE_DOUBLE, 2); pWriteDouble(ps, load<f64>(bp + 40));
    pWriteFieldBegin(ps, TTYPE_BOOL, 3); pWriteBool(ps, load<u8>(bp + 48) != 0);
    pWriteFieldStop(ps);
    pWriteStructEnd(ps);
  }

  // Field 20 (delta > 15!): shardIds (Set<i64>)
  const ssetCnt = <u32>load<u8>(batchPtr + 418);
  pWriteFieldBegin(ps, TTYPE_SET, 20);
  pWriteListBegin(ps, TTYPE_I64, ssetCnt);
  for (let i: u32 = 0; i < ssetCnt; i++) {
    pWriteI64(ps, load<i64>(batchPtr + 8136 + <usize>(i * 8)));
  }

  // Field 21: extraFlags (i32)
  pWriteFieldBegin(ps, TTYPE_I32, 21);
  pWriteI32(ps, load<i32>(batchPtr + 8200));

  // Field 22: isDryRun (bool)
  pWriteFieldBegin(ps, TTYPE_BOOL, 22);
  pWriteBool(ps, load<u8>(batchPtr + 8204) != 0);

  // Field 23: optional auditNote (string)
  const noteLen = <u32>load<u8>(batchPtr + 8205);
  if (noteLen > 0) {
    pWriteFieldBegin(ps, TTYPE_STRING, 23);
    pWriteBinary(ps, batchPtr + 8208, noteLen);
  }

  pWriteFieldStop(ps);
  pWriteStructEnd(ps);
  return !wcErr(ps);
}

export function decodeTraceBatch(ps: usize, proto: u8, outBatch: usize, v1SkipUnknown: bool): bool {
  for (let i: usize = 0; i < BATCH_SIZE; i++) store<u8>(outBatch + i, 0);
  store<u8>(ps + 16, proto);
  if (proto == PROTO_COMPACT) cmpResetState(ps);

  if (!pReadMessageBegin(ps, SCRATCH_STR, 64, TMP_NLEN, TMP_MTYPE, TMP_SEQ)) return false;
  store<i32>(outBatch + 0, load<i32>(TMP_SEQ));
  store<u8>(outBatch + 4, load<u8>(TMP_MTYPE));

  pReadStructBegin(ps);
  while (true) {
    if (!pReadFieldBegin(ps, TMP_FT, TMP_FID)) return false;
    const ft = load<u8>(TMP_FT);
    if (ft == TTYPE_STOP) break;
    const fid = load<i16>(TMP_FID);

    if (fid == 1 && ft == TTYPE_I64) {
      store<i64>(outBatch + 8, pReadI64(ps));
    } else if (fid == 2 && ft == TTYPE_STRUCT) {
      const procPtr = outBatch + 16;
      pReadStructBegin(ps);
      while (true) {
        if (!pReadFieldBegin(ps, TMP_FT, TMP_FID)) return false;
        const pft = load<u8>(TMP_FT);
        if (pft == TTYPE_STOP) break;
        const pfid = load<i16>(TMP_FID);
        if (pfid == 1 && pft == TTYPE_STRING) {
          const n = pReadBinary(ps, procPtr + 4, 32);
          if (n < 0) return false;
          store<u8>(procPtr + 0, <u8>n);
        } else if (pfid == 2 && pft == TTYPE_I32) {
          store<i32>(procPtr + 36, pReadI32(ps));
        } else if (pfid == 3 && pft == TTYPE_LIST) {
          if (!pReadListBegin(ps, TMP_ET, TMP_SZ)) return false;
          const sz = load<u32>(TMP_SZ);
          if (load<u8>(TMP_ET) != TTYPE_I32 || sz > 6) return false;
          store<u8>(procPtr + 64, <u8>sz);
          for (let i: u32 = 0; i < sz; i++) {
            store<i32>(procPtr + 40 + <usize>(i * 4), pReadI32(ps));
          }
        } else if (pfid == 4 && pft == TTYPE_LIST) {
          if (!pReadListBegin(ps, TMP_ET, TMP_SZ)) return false;
          const sz = load<u32>(TMP_SZ);
          if (load<u8>(TMP_ET) != TTYPE_STRUCT || sz > 4) return false;
          store<u8>(procPtr + 68, <u8>sz);
          for (let i: u32 = 0; i < sz; i++) {
            if (!readTag(ps, procPtr + 76 + <usize>i * TAG_SIZE)) return false;
          }
        } else {
          if (!pSkip(ps, pft)) return false;
        }
      }
      pReadStructEnd(ps);
    } else if (fid == 3 && ft == TTYPE_LIST && !v1SkipUnknown) {
      if (!pReadListBegin(ps, TMP_ET, TMP_SZ)) return false;
      const sz = load<u32>(TMP_SZ);
      if (load<u8>(TMP_ET) != TTYPE_STRUCT || sz > 6) return false;
      store<u8>(outBatch + 416, <u8>sz);
      for (let i: u32 = 0; i < sz; i++) {
        if (!readSpan(ps, outBatch + 424 + <usize>i * SPAN_SIZE)) return false;
      }
    } else if (fid == 4 && ft == TTYPE_MAP && !v1SkipUnknown) {
      if (!pReadMapBegin(ps, TMP_KT, TMP_VT, TMP_SZ)) return false;
      const sz = load<u32>(TMP_SZ);
      if (sz > 4) return false;
      store<u8>(outBatch + 417, <u8>sz);
      for (let i: u32 = 0; i < sz; i++) {
        const bp = outBatch + 7912 + <usize>i * BUCKET_SIZE;
        const n = pReadBinary(ps, bp + 8, 24);
        if (n < 0) return false;
        store<u8>(bp + 0, <u8>n);
        pReadStructBegin(ps);
        while (true) {
          if (!pReadFieldBegin(ps, TMP_FT, TMP_FID)) return false;
          const bft = load<u8>(TMP_FT);
          if (bft == TTYPE_STOP) break;
          const bfid = load<i16>(TMP_FID);
          if (bfid == 1 && bft == TTYPE_I64) store<i64>(bp + 32, pReadI64(ps));
          else if (bfid == 2 && bft == TTYPE_DOUBLE) store<f64>(bp + 40, pReadDouble(ps));
          else if (bfid == 3 && bft == TTYPE_BOOL) store<u8>(bp + 48, pReadBool(ps) ? 1 : 0);
          else if (!pSkip(ps, bft)) return false;
        }
        pReadStructEnd(ps);
      }
    } else if (fid == 20 && ft == TTYPE_SET && !v1SkipUnknown) {
      if (!pReadListBegin(ps, TMP_ET, TMP_SZ)) return false;
      const sz = load<u32>(TMP_SZ);
      if (load<u8>(TMP_ET) != TTYPE_I64 || sz > 8) return false;
      store<u8>(outBatch + 418, <u8>sz);
      for (let i: u32 = 0; i < sz; i++) {
        store<i64>(outBatch + 8136 + <usize>(i * 8), pReadI64(ps));
      }
    } else if (fid == 21 && ft == TTYPE_I32) {
      store<i32>(outBatch + 8200, pReadI32(ps));
    } else if (fid == 22 && ft == TTYPE_BOOL) {
      store<u8>(outBatch + 8204, pReadBool(ps) ? 1 : 0);
    } else if (fid == 23 && ft == TTYPE_STRING) {
      const n = pReadBinary(ps, outBatch + 8208, 48);
      if (n < 0) return false;
      store<u8>(outBatch + 8205, <u8>n);
    } else {
      // Unknown or v2-only fields (List<Span>, Map<string,Bucket>, Set<i64>) are skipped cleanly!
      if (!pSkip(ps, ft)) return false;
    }
  }
  pReadStructEnd(ps);
  return !wcErr(ps);
}
