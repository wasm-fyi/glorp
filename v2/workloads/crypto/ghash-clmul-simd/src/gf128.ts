// GF(2^128) GHASH four-bit nibble-table SIMD128 multiplier (NIST SP 800-38D).
// Uses i8x16.swizzle for constant-time 4-bit modular reduction LUTs and byte-shift permutations.

// Static 16-entry nibble table M0[0..15] (16 * 16 = 256 bytes)
const TABLE_PTR: usize = memory.data(256);
const TAIL_PTR: usize = memory.data(16);

// Static 16-byte reduction LUTs (high byte and low byte of rem * (x^7 + x^2 + x + 1) mod x^128)
// Bit 3 (0x08) -> x^128 = 0xE100, Bit 2 (0x04) -> 0x7080, Bit 1 (0x02) -> 0x3840, Bit 0 (0x01) -> 0x1C20.
const REDUCE_HI: v128 = i8x16(
  <i8>0x00, <i8>0x1c, <i8>0x38, <i8>0x24, <i8>0x70, <i8>0x6c, <i8>0x48, <i8>0x54,
  <i8>0xe1, <i8>0xfd, <i8>0xd9, <i8>0xc5, <i8>0x91, <i8>0x8d, <i8>0xa9, <i8>0xb5
);

const REDUCE_LO: v128 = i8x16(
  <i8>0x00, <i8>0x20, <i8>0x40, <i8>0x60, <i8>0x80, <i8>0xa0, <i8>0xc0, <i8>0xe0,
  <i8>0x00, <i8>0x20, <i8>0x40, <i8>0x60, <i8>0x80, <i8>0xa0, <i8>0xc0, <i8>0xe0
);

// Shuffle index for right-shifting a 16-byte vector by 1 byte (lane 0 becomes 0 via -128)
const SHR1_BYTE_IDX: v128 = i8x16(
  -128, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14
);

// Extract lane 15 into lane 0 (and zero lanes 1..15)
const LANE15_TO_0_IDX: v128 = i8x16(
  15, -128, -128, -128, -128, -128, -128, -128,
  -128, -128, -128, -128, -128, -128, -128, -128
);

// Move lane 0 into lane 1 (zero all other lanes)
const LANE0_TO_1_IDX: v128 = i8x16(
  -128, 0, -128, -128, -128, -128, -128, -128,
  -128, -128, -128, -128, -128, -128, -128, -128
);

const MASK_LO_NIBBLE_LANE0: v128 = i8x16(
  0x0f, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
);

const MASK_OUT_NONZERO_HI: v128 = i8x16(
  0, -128, -128, -128, -128, -128, -128, -128,
  -128, -128, -128, -128, -128, -128, -128, -128
);

const MASK_OUT_NONZERO_LO: v128 = i8x16(
  -128, 0, -128, -128, -128, -128, -128, -128,
  -128, -128, -128, -128, -128, -128, -128, -128
);

// Multiply a 128-bit vector by x (right-shift by 1 bit in GCM reflected order, reducing LSB with 0xE1)
@inline
function mulX(v: v128): v128 {
  const lsb: u32 = <u32>i8x16.extract_lane_u(v, 15) & 1;
  const prevBytes = i8x16.swizzle(v, SHR1_BYTE_IDX);
  const shifted = v128.or(i8x16.shr_u(v, 1), i8x16.shl(prevBytes, 7));
  const mask: i8 = <i8>(<u8>(0 - lsb) & 0xe1);
  const red = i8x16.replace_lane(i8x16.splat(0), 0, mask);
  return v128.xor(shifted, red);
}

// Multiply a 128-bit vector by x^4 in GF(2^128) using i8x16.swizzle 4-bit reduction LUTs
@inline
function mulX4Simd(z: v128): v128 {
  const remLane0 = v128.and(i8x16.swizzle(z, LANE15_TO_0_IDX), MASK_LO_NIBBLE_LANE0);
  const prevBytes = i8x16.swizzle(z, SHR1_BYTE_IDX);
  const shifted = v128.or(i8x16.shr_u(z, 4), i8x16.shl(prevBytes, 4));
  const idxHi = v128.or(remLane0, MASK_OUT_NONZERO_HI);
  const idxLo = v128.or(i8x16.swizzle(remLane0, LANE0_TO_1_IDX), MASK_OUT_NONZERO_LO);
  const redHi = i8x16.swizzle(REDUCE_HI, idxHi);
  const redLo = i8x16.swizzle(REDUCE_LO, idxLo);
  return v128.xor(shifted, v128.or(redHi, redLo));
}

// Precompute Shoup's 4-bit table M0[0..15] for hash subkey H
export function ghashInitTable(hVec: v128): void {
  const zero = i8x16.splat(0);
  v128.store(TABLE_PTR, zero);

  v128.store(TABLE_PTR + (8 << 4), hVec);
  const h1 = mulX(hVec);
  v128.store(TABLE_PTR + (4 << 4), h1);
  const h2 = mulX(h1);
  v128.store(TABLE_PTR + (2 << 4), h2);
  const h3 = mulX(h2);
  v128.store(TABLE_PTR + (1 << 4), h3);

  for (let i: u32 = 1; i < 16; i++) {
    if ((i & (i - 1)) != 0) {
      let acc = zero;
      if ((i & 8) != 0) acc = v128.xor(acc, v128.load(TABLE_PTR + (8 << 4)));
      if ((i & 4) != 0) acc = v128.xor(acc, v128.load(TABLE_PTR + (4 << 4)));
      if ((i & 2) != 0) acc = v128.xor(acc, v128.load(TABLE_PTR + (2 << 4)));
      if ((i & 1) != 0) acc = v128.xor(acc, v128.load(TABLE_PTR + (1 << 4)));
      v128.store(TABLE_PTR + (<usize>i << 4), acc);
    }
  }
}

// Constant-time lookup of M0[idx] across all 16 table entries
@inline
function lookupM0ConstantTime(idx: u8): v128 {
  const target = i8x16.splat(<i8>idx);
  let acc = i8x16.splat(0);
  for (let k: i32 = 1; k < 16; k++) {
    const kVec = i8x16.splat(<i8>k);
    const eqMask = i8x16.eq(target, kVec);
    const entry = v128.load(TABLE_PTR + (<usize>k << 4));
    acc = v128.xor(acc, v128.and(entry, eqMask));
  }
  return acc;
}

// Compute Z = X * H in GF(2^128) using the precomputed 4-bit table in TABLE_PTR
export function ghashMulBlock(x: v128): v128 {
  let z = i8x16.splat(0);

  for (let b: i32 = 15; b >= 0; b--) {
    let byteVal: u8;
    switch (b) {
      case 15: byteVal = <u8>i8x16.extract_lane_u(x, 15); break;
      case 14: byteVal = <u8>i8x16.extract_lane_u(x, 14); break;
      case 13: byteVal = <u8>i8x16.extract_lane_u(x, 13); break;
      case 12: byteVal = <u8>i8x16.extract_lane_u(x, 12); break;
      case 11: byteVal = <u8>i8x16.extract_lane_u(x, 11); break;
      case 10: byteVal = <u8>i8x16.extract_lane_u(x, 10); break;
      case 9: byteVal = <u8>i8x16.extract_lane_u(x, 9); break;
      case 8: byteVal = <u8>i8x16.extract_lane_u(x, 8); break;
      case 7: byteVal = <u8>i8x16.extract_lane_u(x, 7); break;
      case 6: byteVal = <u8>i8x16.extract_lane_u(x, 6); break;
      case 5: byteVal = <u8>i8x16.extract_lane_u(x, 5); break;
      case 4: byteVal = <u8>i8x16.extract_lane_u(x, 4); break;
      case 3: byteVal = <u8>i8x16.extract_lane_u(x, 3); break;
      case 2: byteVal = <u8>i8x16.extract_lane_u(x, 2); break;
      case 1: byteVal = <u8>i8x16.extract_lane_u(x, 1); break;
      default: byteVal = <u8>i8x16.extract_lane_u(x, 0); break;
    }

    const lo: u8 = byteVal & 0x0f;
    const hi: u8 = (byteVal >> 4) & 0x0f;

    z = mulX4Simd(z);
    z = v128.xor(z, lookupM0ConstantTime(lo));

    z = mulX4Simd(z);
    z = v128.xor(z, lookupM0ConstantTime(hi));
  }
  return z;
}

// Compute GHASH(H, aadPtr, aadLen, ctPtr, ctLen) -> 16-byte tag in v128
export function computeGhash(
  hVec: v128,
  aadPtr: usize,
  aadLen: u32,
  ctPtr: usize,
  ctLen: u32
): v128 {
  ghashInitTable(hVec);
  let y = i8x16.splat(0);

  let off: u32 = 0;
  while (off + 16 <= aadLen) {
    const blk = v128.load(aadPtr + <usize>off);
    y = ghashMulBlock(v128.xor(y, blk));
    off += 16;
  }
  if (off < aadLen) {
    v128.store(TAIL_PTR, i8x16.splat(0));
    const remLen = aadLen - off;
    memory.copy(TAIL_PTR, aadPtr + <usize>off, <usize>remLen);
    y = ghashMulBlock(v128.xor(y, v128.load(TAIL_PTR)));
  }

  off = 0;
  while (off + 16 <= ctLen) {
    const blk = v128.load(ctPtr + <usize>off);
    y = ghashMulBlock(v128.xor(y, blk));
    off += 16;
  }
  if (off < ctLen) {
    v128.store(TAIL_PTR, i8x16.splat(0));
    const remLen = ctLen - off;
    memory.copy(TAIL_PTR, ctPtr + <usize>off, <usize>remLen);
    y = ghashMulBlock(v128.xor(y, v128.load(TAIL_PTR)));
  }

  const aadBits: u64 = (<u64>aadLen) << 3;
  const ctBits: u64 = (<u64>ctLen) << 3;
  const lenBlk = i64x2(
    <i64>bswap<u64>(aadBits),
    <i64>bswap<u64>(ctBits)
  );
  y = ghashMulBlock(v128.xor(y, lenBlk));
  return y;
}
