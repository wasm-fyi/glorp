import {
  eqMem,
  wcInit,
  wcPos,
  zigzagDecode32,
  zigzagDecode64,
  zigzagEncode32,
  zigzagEncode64
} from "./arena";
import {
  cmpReadFieldBegin,
  cmpReadI32,
  cmpResetState,
  cmpWriteBool,
  cmpWriteFieldBegin,
  cmpWriteFieldStop,
  cmpWriteI32,
  cmpWriteStructBegin,
  cmpWriteStructEnd
} from "./compact_proto";
import {
  PROTO_BINARY,
  PROTO_COMPACT,
  PROTO_STATE_SIZE,
  TTYPE_BOOL,
  TTYPE_I32,
  TTYPE_STOP
} from "./protocol";
import {
  BATCH_SIZE,
  BUCKET_SIZE,
  LOG_SIZE,
  SPAN_SIZE,
  TAG_SIZE,
  decodeTraceBatch,
  encodeTraceBatch
} from "./rpc_models";

const PS_A: usize = memory.data(96);
const PS_B: usize = memory.data(96);
const WIRE_BIN_A: usize = memory.data(32768);
const WIRE_CMP: usize = memory.data(32768);
const WIRE_BIN_B: usize = memory.data(32768);
const BATCH_A: usize = memory.data(8304);
const BATCH_B: usize = memory.data(8304);
const BATCH_C: usize = memory.data(8304);
const BATCH_V1: usize = memory.data(8304);
const VEC_BUF: usize = memory.data(64);
const TMP_A: usize = memory.data(4);
const TMP_B: usize = memory.data(4);

function splitmix64(state: usize): u64 {
  let s = load<u64>(state) + 0x9e3779b97f4a7c15;
  store<u64>(state, s);
  let z = s;
  z = (z ^ (z >>> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >>> 27)) * 0x94d049bb133111eb;
  return z ^ (z >>> 31);
}

function fnv1a64(h: u64, ptr: usize, len: u32): u64 {
  let acc = h;
  for (let i: u32 = 0; i < len; i++) {
    acc ^= <u64>load<u8>(ptr + <usize>i);
    acc *= 0x100000001b3;
  }
  return acc;
}

function verifyThriftVectors(): bool {
  // 1. ZigZag 32/64 canonical encodings
  if (zigzagEncode32(0) != 0 || zigzagEncode32(-1) != 1 || zigzagEncode32(1) != 2 || zigzagEncode32(-2) != 3) return false;
  if (zigzagEncode32(2147483647) != 4294967294 || zigzagEncode32(-2147483648) != 4294967295) return false;
  if (zigzagDecode32(4294967295) != -2147483648) return false;
  if (zigzagEncode64(-1) != 1 || zigzagDecode64(zigzagEncode64(-1234567890123)) != -1234567890123) return false;

  // 2. TCompactProtocol delta header + bool folding + field delta > 15 fallback
  wcInit(PS_A, VEC_BUF, 64);
  cmpResetState(PS_A);
  cmpWriteStructBegin(PS_A);
  cmpWriteFieldBegin(PS_A, TTYPE_I32, 1);   // delta=1, CT_I32=5 -> 0x15
  cmpWriteI32(PS_A, 1);                     // zigzag(1)=2 -> 0x02
  cmpWriteFieldBegin(PS_A, TTYPE_BOOL, 2);  // delta=1, bool=true -> 0x11
  cmpWriteBool(PS_A, true);
  cmpWriteFieldBegin(PS_A, TTYPE_BOOL, 3);  // delta=1, bool=false -> 0x12
  cmpWriteBool(PS_A, false);
  cmpWriteFieldBegin(PS_A, TTYPE_I32, 20);  // delta=17 (>15) -> 0x05, zigzag(20)=40 (0x28)
  cmpWriteI32(PS_A, -1);                    // zigzag(-1)=1 -> 0x01
  cmpWriteFieldStop(PS_A);                  // 0x00
  cmpWriteStructEnd(PS_A);

  if (wcPos(PS_A) != 8) return false;
  if (load<u8>(VEC_BUF + 0) != 0x15 || load<u8>(VEC_BUF + 1) != 0x02) return false;
  if (load<u8>(VEC_BUF + 2) != 0x11 || load<u8>(VEC_BUF + 3) != 0x12) return false;
  if (load<u8>(VEC_BUF + 4) != 0x05 || load<u8>(VEC_BUF + 5) != 0x28) return false;
  if (load<u8>(VEC_BUF + 6) != 0x01 || load<u8>(VEC_BUF + 7) != 0x00) return false;

  // Read back field 20
  wcInit(PS_B, VEC_BUF, 8);
  cmpResetState(PS_B);
  cmpReadFieldBegin(PS_B, TMP_A, TMP_B);
  if (load<i16>(TMP_B) != 1 || cmpReadI32(PS_B) != 1) return false;
  return true;
}

function fillTag(tagPtr: usize, rng: usize, idx: u32): void {
  for (let i: usize = 0; i < TAG_SIZE; i++) store<u8>(tagPtr + i, 0);
  const r = splitmix64(rng);
  const klen: u8 = <u8>(4 + <u32>(r % 12));
  store<u8>(tagPtr + 24, klen);
  for (let i: u32 = 0; i < <u32>klen; i++) {
    store<u8>(tagPtr + <usize>i, <u8>(97 + ((<u32>(r >> <u64>((i % 7) * 5)) + i + idx) % 26)));
  }
  const vt: u8 = <u8>((idx + <u32>(r & 3)) & 3);
  store<u8>(tagPtr + 25, vt);
  if (vt == 0) {
    const slen: u8 = <u8>(6 + <u32>((r >> 8) % 20));
    store<u8>(tagPtr + 58, slen);
    for (let i: u32 = 0; i < <u32>slen; i++) {
      store<u8>(tagPtr + 26 + <usize>i, <u8>(65 + ((<u32>(r >> <u64>((i % 6) * 6)) + i) % 26)));
    }
  } else if (vt == 1) {
    store<i64>(tagPtr + 64, <i64>splitmix64(rng));
  } else if (vt == 2) {
    store<u8>(tagPtr + 72, <u8>((r >> 16) & 1));
  } else {
    const val: f64 = <f64>(<i32>(<u32>(r & 0xffff))) / 16.0;
    store<f64>(tagPtr + 72, val);
  }
}

function buildSyntheticBatch(batchPtr: usize, rng: usize, round: u32): void {
  for (let i: usize = 0; i < BATCH_SIZE; i++) store<u8>(batchPtr + i, 0);
  const r0 = splitmix64(rng);

  store<i32>(batchPtr + 0, <i32>(1000 + round));
  store<u8>(batchPtr + 4, <u8>(1 + (round % 4)));
  store<i64>(batchPtr + 8, <i64>(1700000000000 + <u64>round * 1000));

  // ProcessMeta
  const procPtr = batchPtr + 16;
  store<u8>(procPtr + 0, 12);
  for (let i: u32 = 0; i < 12; i++) {
    store<u8>(procPtr + 4 + <usize>i, <u8>(97 + ((round + i) % 26)));
  }
  store<i32>(procPtr + 36, <i32>(r0 & 0x7fffffff));
  const scnt: u8 = <u8>(2 + (round % 5));
  store<u8>(procPtr + 64, scnt);
  for (let i: u32 = 0; i < <u32>scnt; i++) {
    store<i32>(procPtr + 40 + <usize>(i * 4), <i32>splitmix64(rng));
  }
  const ptcnt: u8 = <u8>(1 + (round % 4));
  store<u8>(procPtr + 68, ptcnt);
  for (let i: u32 = 0; i < <u32>ptcnt; i++) {
    fillTag(procPtr + 76 + <usize>i * TAG_SIZE, rng, i);
  }

  // Spans
  const spanCnt: u8 = <u8>(2 + (round % 5));
  store<u8>(batchPtr + 416, spanCnt);
  for (let s: u32 = 0; s < <u32>spanCnt; s++) {
    const sp = batchPtr + 424 + <usize>s * SPAN_SIZE;
    store<i64>(sp + 0, <i64>splitmix64(rng));
    store<i64>(sp + 8, <i64>splitmix64(rng));
    store<i64>(sp + 16, <i64>splitmix64(rng));
    store<i64>(sp + 24, <i64>splitmix64(rng));
    store<i64>(sp + 32, <i64>(1700000000000000 + <u64>s * 500));
    store<i64>(sp + 40, <i64>(100 + (<u64>s * 733)));
    store<i32>(sp + 48, <i32>(s * 17 - 500));
    const oplen: u8 = <u8>(8 + ((round + s) % 16));
    store<u8>(sp + 52, oplen);
    store<u8>(sp + 53, <u8>((round + s) & 1));
    for (let k: u32 = 0; k < <u32>oplen; k++) {
      store<u8>(sp + 56 + <usize>k, <u8>(97 + ((round + s + k) % 26)));
    }

    const tcnt: u8 = <u8>(2 + ((round + s) % 5));
    store<u8>(sp + 88, tcnt);
    for (let t: u32 = 0; t < <u32>tcnt; t++) {
      fillTag(sp + 96 + <usize>t * TAG_SIZE, rng, t + s);
    }

    const lcnt: u8 = <u8>(1 + (s & 1));
    store<u8>(sp + 89, lcnt);
    for (let l: u32 = 0; l < <u32>lcnt; l++) {
      const lp = sp + 576 + <usize>l * LOG_SIZE;
      store<i64>(lp + 0, <i64>(1700000000000000 + <u64>(l * 250)));
      store<i16>(lp + 8, <i16>(l + 1));
      const ltcnt: u8 = <u8>(1 + ((round + l) % 3));
      store<u8>(lp + 10, ltcnt);
      for (let lt: u32 = 0; lt < <u32>ltcnt; lt++) {
        fillTag(lp + 16 + <usize>lt * TAG_SIZE, rng, lt + 7);
      }
    }
  }

  // MetricBuckets
  const bcnt: u8 = <u8>(1 + (round % 4));
  store<u8>(batchPtr + 417, bcnt);
  for (let b: u32 = 0; b < <u32>bcnt; b++) {
    const bp = batchPtr + 7912 + <usize>b * BUCKET_SIZE;
    const nlen: u8 = <u8>(6 + (b % 10));
    store<u8>(bp + 0, nlen);
    for (let k: u32 = 0; k < <u32>nlen; k++) {
      store<u8>(bp + 8 + <usize>k, <u8>(109 + ((b + k) % 12)));
    }
    store<i64>(bp + 32, <i64>(splitmix64(rng) & 0xffffffff));
    store<f64>(bp + 40, <f64>(1 + round + b) * 0.25);
    store<u8>(bp + 48, <u8>((round + b) & 1));
  }

  // ShardSet
  const ssetCnt: u8 = <u8>(2 + (round % 7));
  store<u8>(batchPtr + 418, ssetCnt);
  for (let i: u32 = 0; i < <u32>ssetCnt; i++) {
    store<i64>(batchPtr + 8136 + <usize>(i * 8), <i64>splitmix64(rng));
  }

  store<i32>(batchPtr + 8200, <i32>(-100000 + <i32>(round * 7919)));
  store<u8>(batchPtr + 8204, <u8>(round & 1));
  if ((round % 3) != 0) {
    const nlen: u8 = <u8>(12 + (round % 24));
    store<u8>(batchPtr + 8205, nlen);
    for (let i: u32 = 0; i < <u32>nlen; i++) {
      store<u8>(batchPtr + 8208 + <usize>i, <u8>(65 + ((round + i) % 26)));
    }
  }
}

export function benchmark(): u64 {
  if (!verifyThriftVectors()) return 0;

  let checksum: u64 = 14695981039346656037;
  const rngPtr = memory.data(8);
  store<u64>(rngPtr, 0x5448524946545f56);

  for (let round: u32 = 0; round < 64; round++) {
    buildSyntheticBatch(BATCH_A, rngPtr, round);

    // 1. Encode v2 Batch using TBinaryProtocol
    wcInit(PS_A, WIRE_BIN_A, 32768);
    if (!encodeTraceBatch(PS_A, PROTO_BINARY, BATCH_A)) return 0;
    const binLenA = wcPos(PS_A);

    // 2. Decode with full v2 reader (Binary)
    wcInit(PS_B, WIRE_BIN_A, binLenA);
    if (!decodeTraceBatch(PS_B, PROTO_BINARY, BATCH_B, false)) return 0;
    if (wcPos(PS_B) != binLenA) return 0;

    // 3. Also test v1 reader skipping unknown v2 fields (Spans, Metrics, ShardSet) on Binary
    wcInit(PS_B, WIRE_BIN_A, binLenA);
    if (!decodeTraceBatch(PS_B, PROTO_BINARY, BATCH_V1, true)) return 0;
    if (wcPos(PS_B) != binLenA) return 0;
    if (load<i64>(BATCH_V1 + 8) != load<i64>(BATCH_A + 8)) return 0;
    if (load<i32>(BATCH_V1 + 8200) != load<i32>(BATCH_A + 8200)) return 0;
    if (load<u8>(BATCH_V1 + 8204) != load<u8>(BATCH_A + 8204)) return 0;

    // 4. Transcode decoded BATCH_B -> TCompactProtocol
    wcInit(PS_A, WIRE_CMP, 32768);
    if (!encodeTraceBatch(PS_A, PROTO_COMPACT, BATCH_B)) return 0;
    const cmpLen = wcPos(PS_A);
    if (cmpLen >= binLenA) return 0; // Compact protocol must be smaller than Binary

    // 5. Test v1 reader skipping unknown nested structs/maps/sets on CompactProtocol!
    wcInit(PS_B, WIRE_CMP, cmpLen);
    if (!decodeTraceBatch(PS_B, PROTO_COMPACT, BATCH_V1, true)) return 0;
    if (wcPos(PS_B) != cmpLen) return 0;
    if (load<i64>(BATCH_V1 + 8) != load<i64>(BATCH_A + 8)) return 0;
    if (load<i32>(BATCH_V1 + 8200) != load<i32>(BATCH_A + 8200)) return 0;
    if (load<u8>(BATCH_V1 + 8204) != load<u8>(BATCH_A + 8204)) return 0;

    // 6. Decode full v2 from Compact -> re-encode to Binary -> verify byte-exact round-trip!
    wcInit(PS_B, WIRE_CMP, cmpLen);
    if (!decodeTraceBatch(PS_B, PROTO_COMPACT, BATCH_C, false)) return 0;
    if (wcPos(PS_B) != cmpLen) return 0;

    wcInit(PS_A, WIRE_BIN_B, 32768);
    if (!encodeTraceBatch(PS_A, PROTO_BINARY, BATCH_C)) return 0;
    const binLenB = wcPos(PS_A);
    if (binLenB != binLenA || !eqMem(WIRE_BIN_A, WIRE_BIN_B, <usize>binLenA)) return 0;

    checksum = fnv1a64(checksum, WIRE_BIN_B, binLenB);
    checksum = fnv1a64(checksum, WIRE_CMP, cmpLen);
    checksum ^= (<u64>binLenA << 16) | <u64>cmpLen;
    checksum *= 0x100000001b3;
  }

  return checksum;
}
