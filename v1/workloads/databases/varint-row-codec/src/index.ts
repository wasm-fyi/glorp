import {
  putVarint64,
  getVarint64,
  getVarintLen,
  floatToSortableU64,
  sortableU64ToFloat,
} from "./varint";
import {
  COL_STRIDE,
  KIND_NULL,
  KIND_INT,
  KIND_FLOAT,
  KIND_BLOB,
  KIND_TEXT,
  encodeRecord,
  decodeRecord,
} from "./record";

const MAX_COLS: i32 = 8;
const SRC_COLS_PTR: usize = memory.data(MAX_COLS * <i32>COL_STRIDE);
const DEC_COLS_PTR: usize = memory.data(MAX_COLS * <i32>COL_STRIDE);
const SRC_BLOB_PTR: usize = memory.data(1024);
const DEC_BLOB_PTR: usize = memory.data(1024);
const REC_BUF_PTR: usize = memory.data(2048);
const VAR_A_PTR: usize = memory.data(16);
const VAR_B_PTR: usize = memory.data(16);

const BOUNDARIES_PTR: usize = memory.data<u64>([
  0, 1, 240, 241, 2287, 2288, 67823, 67824, 16777215, 16777216,
  0xffffffff, 0x100000000,
  0xffffffffff, 0x10000000000,
  0xffffffffffff, 0x1000000000000,
  0xffffffffffffff, 0x100000000000000,
  0xffffffffffffffff,
]);
const BOUNDARIES_LEN: i32 = 19;

const FLOATS_PTR: usize = memory.data<f64>([-1e9, -42.5, -0.0001, 0.0, 0.0001, 42.5, 1e9]);
const FLOATS_LEN: i32 = 7;

function fnvU64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

function fnvBytes(h: u64, ptr: usize, len: i32): u64 {
  let acc = h;
  for (let i: i32 = 0; i < len; i++) {
    acc = (acc ^ <u64>load<u8>(ptr + <usize>i)) * 1099511628211;
  }
  return acc;
}

function splitmix64(state: u64): u64 {
  let z = state + 0x9e3779b97f4a7c15;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

function cmpEncodedBytes(aPtr: usize, aLen: i32, bPtr: usize, bLen: i32): i32 {
  const n: i32 = aLen < bLen ? aLen : bLen;
  for (let i: i32 = 0; i < n; i++) {
    const ca: u8 = load<u8>(aPtr + <usize>i);
    const cb: u8 = load<u8>(bPtr + <usize>i);
    if (ca != cb) return <i32>ca - <i32>cb;
  }
  return aLen - bLen;
}

function verifyVarintOrderAndRoundTrip(h: u64): u64 {
  let acc = h;
  let prevLen: i32 = 0;
  for (let i: i32 = 0; i < BOUNDARIES_LEN; i++) {
    const v: u64 = load<u64>(BOUNDARIES_PTR + <usize>i * 8);
    const wLen: i32 = putVarint64(VAR_A_PTR, v);
    const rLen: i32 = getVarintLen(load<u8>(VAR_A_PTR));
    const dec: u64 = getVarint64(VAR_A_PTR);
    if (wLen != rLen || dec != v) return 0xDEAD0001;

    if (i > 0) {
      if (cmpEncodedBytes(VAR_B_PTR, prevLen, VAR_A_PTR, wLen) >= 0) {
        return 0xDEAD0002;
      }
    }
    for (let k: i32 = 0; k < wLen; k++) {
      store<u8>(VAR_B_PTR + <usize>k, load<u8>(VAR_A_PTR + <usize>k));
    }
    prevLen = wLen;
    acc = fnvU64(acc, <u64>wLen);
    acc = fnvBytes(acc, VAR_A_PTR, wLen);
  }

  // Test order-preserving float64 sortable encoding
  let prevSortU: u64 = 0;
  for (let i: i32 = 0; i < FLOATS_LEN; i++) {
    const f: f64 = load<f64>(FLOATS_PTR + <usize>i * 8);
    const su: u64 = floatToSortableU64(f);
    const back: f64 = sortableU64ToFloat(su);
    if (reinterpret<u64>(back) != reinterpret<u64>(f)) return 0xDEAD0003;
    if (i > 0 && su <= prevSortU) return 0xDEAD0004;
    prevSortU = su;
    acc = fnvU64(acc, su);
  }

  return acc;
}

export function benchmark(): u64 {
  let h: u64 = 14695981039346656037;
  h = verifyVarintOrderAndRoundTrip(h);
  if (h <= 0xDEADFFFF) return h;

  let rng: u64 = 0x5351_4C69_7465_3456;

  // Encode & decode 256 heterogeneous typed rows
  for (let row: i32 = 0; row < 256; row++) {
    let blobOff: usize = 0;
    const nCols: i32 = 5 + (row & 3); // 5..8 columns

    for (let c: i32 = 0; c < nCols; c++) {
      rng = splitmix64(rng);
      const cp: usize = SRC_COLS_PTR + <usize>c * COL_STRIDE;
      const mode: i32 = <i32>((rng + <u64>c) % 6);

      if (mode == 0) {
        store<u8>(cp, KIND_NULL);
        store<i32>(cp + 4, 0);
        store<i64>(cp + 8, 0);
        store<u32>(cp + 16, 0);
      } else if (mode == 1 || mode == 2) {
        // Exercise 0, 1, i8, i16, i24, i32, i48, i64 serial types
        let iv: i64 = 0;
        const tier: i32 = (row + c) & 7;
        if (tier == 0) iv = 0;
        else if (tier == 1) iv = 1;
        else if (tier == 2) iv = <i64>(<i8>(rng & 0xff));
        else if (tier == 3) iv = <i64>(<i16>(rng & 0xffff));
        else if (tier == 4) iv = <i64>(<i32>(rng & 0x7fffff)) - 4000000;
        else if (tier == 5) iv = <i64>(<i32>(rng & 0xffffffff));
        else if (tier == 6) iv = <i64>(rng & 0x7fffffffffff) - 0x3fffffffffff;
        else iv = <i64>rng;

        store<u8>(cp, KIND_INT);
        store<i32>(cp + 4, 0);
        store<i64>(cp + 8, iv);
        store<u32>(cp + 16, 0);
      } else if (mode == 3) {
        const fv: f64 = (<f64>(<i32>(rng & 0xffff) - 32768)) * 0.0625;
        store<u8>(cp, KIND_FLOAT);
        store<i32>(cp + 4, 0);
        store<f64>(cp + 8, fv);
        store<u32>(cp + 16, 0);
      } else {
        const isText: bool = mode == 4;
        const bLen: i32 = 1 + <i32>((rng >> 16) % 31);
        const dst: usize = SRC_BLOB_PTR + blobOff;
        for (let k: i32 = 0; k < bLen; k++) {
          const byteVal: u8 = isText
            ? <u8>(97 + ((<i32>(rng >> (<u64>(k & 7) * 4)) + k) % 26))
            : <u8>((rng >> (<u64>(k & 7) * 8)) ^ <u64>k);
          store<u8>(dst + <usize>k, byteVal);
        }
        store<u8>(cp, isText ? KIND_TEXT : KIND_BLOB);
        store<i32>(cp + 4, bLen);
        store<i64>(cp + 8, 0);
        store<u32>(cp + 16, <u32>dst);
        blobOff += <usize>bLen;
      }
    }

    const encLen: i32 = encodeRecord(SRC_COLS_PTR, nCols, REC_BUF_PTR);
    if (encLen <= 0 || encLen >= 2048) return 0xDEAD0005;

    const decCols: i32 = decodeRecord(REC_BUF_PTR, DEC_COLS_PTR, DEC_BLOB_PTR);
    if (decCols != nCols) return 0xDEAD0006;

    for (let c: i32 = 0; c < nCols; c++) {
      const sp: usize = SRC_COLS_PTR + <usize>c * COL_STRIDE;
      const dp: usize = DEC_COLS_PTR + <usize>c * COL_STRIDE;
      const sk: u8 = load<u8>(sp);
      const dk: u8 = load<u8>(dp);
      if (sk != dk) return 0xDEAD0007;

      if (sk == KIND_INT) {
        const sv: i64 = load<i64>(sp + 8);
        const dv: i64 = load<i64>(dp + 8);
        if (sv != dv) return 0xDEAD0008;
        h = fnvU64(h, <u64>dv);
      } else if (sk == KIND_FLOAT) {
        const sb: u64 = load<u64>(sp + 8);
        const db: u64 = load<u64>(dp + 8);
        if (sb != db) return 0xDEAD0009;
        h = fnvU64(h, db);
      } else if (sk == KIND_BLOB || sk == KIND_TEXT) {
        const sLen: i32 = load<i32>(sp + 4);
        const dLen: i32 = load<i32>(dp + 4);
        if (sLen != dLen) return 0xDEAD000a;
        const sPtr: usize = <usize>load<u32>(sp + 16);
        const dPtr: usize = <usize>load<u32>(dp + 16);
        for (let k: i32 = 0; k < sLen; k++) {
          if (load<u8>(sPtr + <usize>k) != load<u8>(dPtr + <usize>k)) {
            return 0xDEAD000b;
          }
        }
        h = fnvBytes(h, dPtr, dLen);
      }
    }

    h = fnvU64(h, <u64>encLen);
    h = fnvBytes(h, REC_BUF_PTR, encLen);
  }

  return h;
}
