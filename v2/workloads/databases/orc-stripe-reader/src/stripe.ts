import {
  decodeBoolStream,
  decodeRleV2Stream,
  encodeBoolStream,
  encodeDelta,
  encodeDirect,
  encodePatchedBase,
  encodeShortRepeat,
} from "./rlev2";

export const STRIPE_ROWS: i32 = 1024;
export const NUM_COLS: i32 = 4;
export const NUM_STRIPES: i32 = 6;

// Static memory layout (zero GC/malloc allocations)
const MEM_PRESENT_FLAGS = memory.data(STRIPE_ROWS);
const MEM_PRESENT_BYTES = memory.data(STRIPE_ROWS / 8 + 16);
const MEM_EXPECTED_VALS = memory.data(STRIPE_ROWS * 8);
const MEM_DECODED_VALS  = memory.data(STRIPE_ROWS * 8);
const MEM_DECODED_I32   = memory.data(STRIPE_ROWS * 4);
const MEM_OUT_FLAGS     = memory.data(STRIPE_ROWS);
const MEM_OUT_MASK      = memory.data(STRIPE_ROWS / 8 + 16);
const MEM_STREAM_BOOL   = memory.data(4096);
const MEM_STREAM_DATA   = memory.data(32768);
const MEM_SCRATCH_U64   = memory.data(8192);
const MEM_PATCH_SCRATCH = memory.data(4096);
const MEM_VARINT_POS    = memory.data(16);

// Stripe footer metadata for each column stream
// 32 bytes per column entry: [presentOff, presentLen, dataOff, dataLen, numPresent, signedFlag, nonNullCount, colChecksumLow]
const MEM_FOOTER = memory.data(NUM_COLS * 32);

function splitmix64(statePtr: usize): u64 {
  let z = load<u64>(statePtr) + 0x9e3779b97f4a7c15;
  store<u64>(statePtr, z);
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

const MEM_RNG = memory.data(8);

function generateColumnAndEncode(
  stripeIdx: i32,
  colIdx: i32,
  boolOff: i32,
  dataOff: i32
): void {
  store<u64>(MEM_RNG, 0x13579bdf2468ace0 + <u64>stripeIdx * 1000003 + <u64>colIdx * 7919);

  // Build present stream with clustered runs of nulls and valid stretches
  let nonNullCount = 0;
  for (let r = 0; r < STRIPE_ROWS; r++) {
    let present: u8 = 1;
    if (colIdx == 1 && (r % 64) >= 56) present = 0;
    else if (colIdx == 2 && ((splitmix64(MEM_RNG) & 15) == 0)) present = 0;
    else if (colIdx == 3 && r >= 400 && r < 432) present = 0;
    store<u8>(MEM_PRESENT_FLAGS + <usize>r, present);
    if (present != 0) nonNullCount++;
  }

  const boolLen = encodeBoolStream(
    MEM_PRESENT_FLAGS,
    STRIPE_ROWS,
    MEM_STREAM_BOOL + <usize>boolOff,
    MEM_PRESENT_BYTES
  );

  // Populate non-null values exercising all 4 RLEv2 sub-encodings
  const signedVal = (colIdx == 1 || colIdx == 3);
  for (let i = 0; i < nonNullCount; i++) {
    let v: i64 = 0;
    const block = i >> 7; // 128-row segments
    const inBlk = i & 127;
    if (colIdx == 0) {
      // Strictly monotonic / delta-friendly primary keys + occasional constant runs
      v = <i64>(stripeIdx * 2000) + <i64>(i * 3) + <i64>((block & 1) == 0 ? 0 : (inBlk >> 2));
    } else if (colIdx == 1) {
      // Patched Base: mostly small signed values around -40..+80 with outliers
      v = -40 + <i64>((splitmix64(MEM_RNG) & 63));
      if ((i % 29) == 7) v += 50000 + <i64>(i * 13);
    } else if (colIdx == 2) {
      // Mix of short repeats (runs of 6..8) and direct high-entropy values
      if ((i % 32) < 8) {
        v = <i64>(4200 + (block * 17));
      } else {
        v = <i64>(splitmix64(MEM_RNG) & 0xFFFFF);
      }
    } else {
      // Signed zig-zag direct + delta segments
      if ((block & 1) == 0) {
        v = 10000 - <i64>(i * 7);
      } else {
        v = <i64>(<i32>(splitmix64(MEM_RNG) & 0x3FFF)) - 8192;
      }
    }
    store<i64>(MEM_EXPECTED_VALS + <usize>(i * 8), v);
  }

  // Encode nonNullCount values into MEM_STREAM_DATA + dataOff using all 4 RLEv2 sub-encodings
  let dPos = dataOff;
  let idx = 0;
  while (idx < nonNullCount) {
    // Check for short repeat (3..10 identical values)
    const first = load<i64>(MEM_EXPECTED_VALS + <usize>(idx * 8));
    let rep = 1;
    while (idx + rep < nonNullCount && rep < 10 && load<i64>(MEM_EXPECTED_VALS + <usize>((idx + rep) * 8)) == first) {
      rep++;
    }
    if (rep >= 3) {
      dPos = encodeShortRepeat(MEM_STREAM_DATA, dPos, first, rep, signedVal);
      idx += rep;
      continue;
    }

    const chunk = (nonNullCount - idx) < 128 ? (nonNullCount - idx) : 128;
    if (colIdx == 0 || (colIdx == 3 && ((idx >> 7) & 1) == 0)) {
      dPos = encodeDelta(MEM_STREAM_DATA, dPos, MEM_EXPECTED_VALS + <usize>(idx * 8), chunk, signedVal, MEM_SCRATCH_U64);
    } else if (colIdx == 1 && !signedVal == false && chunk >= 16) {
      // Patched Base expects non-zigzagged base + positive adjusted diffs
      dPos = encodePatchedBase(MEM_STREAM_DATA, dPos, MEM_EXPECTED_VALS + <usize>(idx * 8), chunk, 7, MEM_SCRATCH_U64, MEM_PATCH_SCRATCH);
    } else {
      dPos = encodeDirect(MEM_STREAM_DATA, dPos, MEM_EXPECTED_VALS + <usize>(idx * 8), chunk, signedVal, MEM_SCRATCH_U64);
    }
    idx += chunk;
  }

  const fOff = <usize>(colIdx * 32);
  store<i32>(MEM_FOOTER + fOff + 0, boolOff);
  store<i32>(MEM_FOOTER + fOff + 4, boolLen);
  store<i32>(MEM_FOOTER + fOff + 8, dataOff);
  store<i32>(MEM_FOOTER + fOff + 12, dPos - dataOff);
  store<i32>(MEM_FOOTER + fOff + 16, nonNullCount);
  store<i32>(MEM_FOOTER + fOff + 20, colIdx == 1 ? 0 : (signedVal ? 1 : 0)); // PatchedBase decodes directly without zigzag
}

export function runOrcStripePass(): u64 {
  let digest: u64 = 0xcbf29ce484222325;

  for (let s = 0; s < NUM_STRIPES; s++) {
    let bCursor = 0;
    let dCursor = 0;

    for (let c = 0; c < NUM_COLS; c++) {
      generateColumnAndEncode(s, c, bCursor, dCursor);
      const fOff = <usize>(c * 32);
      const boolOff = load<i32>(MEM_FOOTER + fOff + 0);
      const boolLen = load<i32>(MEM_FOOTER + fOff + 4);
      const dataOff = load<i32>(MEM_FOOTER + fOff + 8);
      const dataLen = load<i32>(MEM_FOOTER + fOff + 12);
      const nonNullCount = load<i32>(MEM_FOOTER + fOff + 16);
      const signedFlag = load<i32>(MEM_FOOTER + fOff + 20) != 0;

      bCursor = boolOff + boolLen;
      dCursor = dataOff + dataLen;

      // Decode boolean present stream
      decodeBoolStream(
        MEM_STREAM_BOOL + <usize>boolOff,
        boolLen,
        STRIPE_ROWS,
        MEM_OUT_FLAGS,
        MEM_OUT_MASK
      );

      // Verify present stream & count
      let decodedPresent = 0;
      for (let r = 0; r < STRIPE_ROWS; r++) {
        const expF = load<u8>(MEM_PRESENT_FLAGS + <usize>r);
        const gotF = load<u8>(MEM_OUT_FLAGS + <usize>r);
        if (expF != gotF) return 0xDEAD0001 + <u64>c;
        if (gotF != 0) decodedPresent++;
      }
      if (decodedPresent != nonNullCount) return 0xDEAD0010 + <u64>c;

      // Decode RLEv2 data stream
      const gotN = decodeRleV2Stream(
        MEM_STREAM_DATA + <usize>dataOff,
        dataLen,
        nonNullCount,
        signedFlag,
        MEM_DECODED_VALS,
        MEM_SCRATCH_U64,
        MEM_VARINT_POS
      );
      if (gotN != nonNullCount) return 0xDEAD0020 + <u64>c;

      // Verify exact round-trip and expand into flat i32 batch (0 for nulls)
      let valIdx = 0;
      for (let r = 0; r < STRIPE_ROWS; r++) {
        if (load<u8>(MEM_OUT_FLAGS + <usize>r) != 0) {
          const expV = load<i64>(MEM_EXPECTED_VALS + <usize>(valIdx * 8));
          const gotV = load<i64>(MEM_DECODED_VALS + <usize>(valIdx * 8));
          if (expV != gotV) return 0xDEAD0030 + <u64>c;
          store<i32>(MEM_DECODED_I32 + <usize>(r * 4), <i32>gotV);
          valIdx++;
        } else {
          store<i32>(MEM_DECODED_I32 + <usize>(r * 4), 0);
        }
      }

      // SIMD128 analytical batch checksum & sum over the flat 1024-row column batch
      let vacc = i32x4.splat(0);
      let vxor = i32x4.splat(0);
      const vmul = i32x4.splat(0x45d9f3b);
      for (let r = 0; r < STRIPE_ROWS; r += 4) {
        const v = v128.load(MEM_DECODED_I32 + <usize>(r * 4));
        vacc = i32x4.add(vacc, v);
        vxor = v128.xor(vxor, i32x4.mul(v, vmul));
      }
      const laneSum: i64 =
        <i64>i32x4.extract_lane(vacc, 0) +
        <i64>i32x4.extract_lane(vacc, 1) +
        <i64>i32x4.extract_lane(vacc, 2) +
        <i64>i32x4.extract_lane(vacc, 3);
      const laneXor: u64 =
        (<u64><u32>i32x4.extract_lane(vxor, 0)) ^
        ((<u64><u32>i32x4.extract_lane(vxor, 1)) << 16) ^
        ((<u64><u32>i32x4.extract_lane(vxor, 2)) << 32) ^
        ((<u64><u32>i32x4.extract_lane(vxor, 3)) << 48);

      digest ^= <u64>laneSum ^ laneXor ^ (<u64>dataLen << 24) ^ (<u64>nonNullCount << 8);
      digest *= 1099511628211;
    }
  }
  return digest;
}
