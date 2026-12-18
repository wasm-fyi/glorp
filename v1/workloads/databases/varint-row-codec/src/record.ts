import { putVarint64, getVarint64, getVarintLen } from "./varint";

// Column descriptor layout in flat linear memory (32 bytes per ColVal):
//   offset 0: kind (u8): 0=NULL, 1=INT(i64), 2=FLOAT(f64), 3=BLOB, 4=TEXT
//   offset 4: dataLen (i32) for BLOB/TEXT
//   offset 8: intVal (i64) or floatVal (f64)
//   offset 16: dataPtr (u32) for BLOB/TEXT
export const COL_STRIDE: usize = 32;
export const KIND_NULL: u8 = 0;
export const KIND_INT: u8 = 1;
export const KIND_FLOAT: u8 = 2;
export const KIND_BLOB: u8 = 3;
export const KIND_TEXT: u8 = 4;

const HEADER_VEC_PTR: usize = memory.data(256);

function intSerialType(v: i64): u64 {
  if (v == 0) return 8;
  if (v == 1) return 9;
  if (v >= -128 && v <= 127) return 1;
  if (v >= -32768 && v <= 32767) return 2;
  if (v >= -8388608 && v <= 8388607) return 3;
  if (v >= -2147483648 && v <= 2147483647) return 4;
  if (v >= -140737488355328 && v <= 140737488355327) return 5;
  return 6;
}

function serialTypePayloadSize(st: u64): i32 {
  if (st == 0 || st == 8 || st == 9) return 0;
  if (st <= 4) return <i32>st;
  if (st == 5) return 6;
  if (st == 6 || st == 7) return 8;
  return <i32>((st - 12) >> 1);
}

function writeBEInt(dst: usize, v: i64, nBytes: i32): void {
  const u: u64 = <u64>v;
  for (let i: i32 = 0; i < nBytes; i++) {
    const shift: u64 = <u64>((nBytes - 1 - i) * 8);
    store<u8>(dst + <usize>i, <u8>((u >> shift) & 0xff));
  }
}

function readBEInt(src: usize, nBytes: i32): i64 {
  const b0: u8 = load<u8>(src);
  let acc: u64 = (b0 & 0x80) != 0 ? 0xffffffffffffffff : 0;
  for (let i: i32 = 0; i < nBytes; i++) {
    acc = (acc << 8) | <u64>load<u8>(src + <usize>i);
  }
  return <i64>acc;
}

export function encodeRecord(colsPtr: usize, numCols: i32, outPtr: usize): i32 {
  // 1. Build serial-type header vector into HEADER_VEC_PTR
  let hdrBodyLen: i32 = 0;
  for (let c: i32 = 0; c < numCols; c++) {
    const cp: usize = colsPtr + <usize>c * COL_STRIDE;
    const kind: u8 = load<u8>(cp);
    let st: u64 = 0;
    if (kind == KIND_NULL) {
      st = 0;
    } else if (kind == KIND_INT) {
      st = intSerialType(load<i64>(cp + 8));
    } else if (kind == KIND_FLOAT) {
      st = 7;
    } else if (kind == KIND_BLOB) {
      const len: u64 = <u64>load<i32>(cp + 4);
      st = 12 + (len << 1);
    } else {
      const len: u64 = <u64>load<i32>(cp + 4);
      st = 13 + (len << 1);
    }
    hdrBodyLen += putVarint64(HEADER_VEC_PTR + <usize>hdrBodyLen, st);
  }

  // Compute total header size including its own varint length prefix
  let totalHdrSize: i32 = hdrBodyLen + 1;
  if (totalHdrSize > 240) {
    totalHdrSize = hdrBodyLen + 2;
  }

  let outPos: i32 = putVarint64(outPtr, <u64>totalHdrSize);
  for (let i: i32 = 0; i < hdrBodyLen; i++) {
    store<u8>(outPtr + <usize>outPos, load<u8>(HEADER_VEC_PTR + <usize>i));
    outPos++;
  }

  // 2. Pack payload buffer sequentially
  for (let c: i32 = 0; c < numCols; c++) {
    const cp: usize = colsPtr + <usize>c * COL_STRIDE;
    const kind: u8 = load<u8>(cp);
    if (kind == KIND_NULL) {
      continue;
    } else if (kind == KIND_INT) {
      const v: i64 = load<i64>(cp + 8);
      const st: u64 = intSerialType(v);
      const sz: i32 = serialTypePayloadSize(st);
      if (sz > 0) {
        writeBEInt(outPtr + <usize>outPos, v, sz);
        outPos += sz;
      }
    } else if (kind == KIND_FLOAT) {
      const fBits: u64 = reinterpret<u64>(load<f64>(cp + 8));
      writeBEInt(outPtr + <usize>outPos, <i64>fBits, 8);
      outPos += 8;
    } else {
      const dLen: i32 = load<i32>(cp + 4);
      const dPtr: usize = <usize>load<u32>(cp + 16);
      for (let k: i32 = 0; k < dLen; k++) {
        store<u8>(outPtr + <usize>outPos, load<u8>(dPtr + <usize>k));
        outPos++;
      }
    }
  }

  return outPos;
}

export function decodeRecord(inPtr: usize, outColsPtr: usize, payloadScratch: usize): i32 {
  const hdrLenLen: i32 = getVarintLen(load<u8>(inPtr));
  const totalHdrSize: i32 = <i32>getVarint64(inPtr);

  let hdrPos: i32 = hdrLenLen;
  let payPos: i32 = totalHdrSize;
  let scratchPos: usize = 0;
  let colIdx: i32 = 0;

  while (hdrPos < totalHdrSize) {
    const b0: u8 = load<u8>(inPtr + <usize>hdrPos);
    const vLen: i32 = getVarintLen(b0);
    const st: u64 = getVarint64(inPtr + <usize>hdrPos);
    hdrPos += vLen;

    const cp: usize = outColsPtr + <usize>colIdx * COL_STRIDE;
    if (st == 0) {
      store<u8>(cp, KIND_NULL);
      store<i32>(cp + 4, 0);
      store<i64>(cp + 8, 0);
      store<u32>(cp + 16, 0);
    } else if (st == 8) {
      store<u8>(cp, KIND_INT);
      store<i32>(cp + 4, 0);
      store<i64>(cp + 8, 0);
      store<u32>(cp + 16, 0);
    } else if (st == 9) {
      store<u8>(cp, KIND_INT);
      store<i32>(cp + 4, 0);
      store<i64>(cp + 8, 1);
      store<u32>(cp + 16, 0);
    } else if (st <= 6) {
      const sz: i32 = serialTypePayloadSize(st);
      store<u8>(cp, KIND_INT);
      store<i32>(cp + 4, 0);
      store<i64>(cp + 8, readBEInt(inPtr + <usize>payPos, sz));
      store<u32>(cp + 16, 0);
      payPos += sz;
    } else if (st == 7) {
      const bits: u64 = <u64>readBEInt(inPtr + <usize>payPos, 8);
      store<u8>(cp, KIND_FLOAT);
      store<i32>(cp + 4, 0);
      store<u64>(cp + 8, bits);
      store<u32>(cp + 16, 0);
      payPos += 8;
    } else {
      const sz: i32 = serialTypePayloadSize(st);
      const isText: bool = (st & 1) != 0;
      const dst: usize = payloadScratch + scratchPos;
      for (let k: i32 = 0; k < sz; k++) {
        store<u8>(dst + <usize>k, load<u8>(inPtr + <usize>(payPos + k)));
      }
      store<u8>(cp, isText ? KIND_TEXT : KIND_BLOB);
      store<i32>(cp + 4, sz);
      store<i64>(cp + 8, 0);
      store<u32>(cp + 16, <u32>dst);
      scratchPos += <usize>sz;
      payPos += sz;
    }
    colIdx++;
  }

  return colIdx;
}
