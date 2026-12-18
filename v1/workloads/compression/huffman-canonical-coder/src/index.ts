// Canonical Huffman Coder (Package-Merge length-limited + 15-bit LUT + prefix tables).
// Pure Wasm 1.0 MVP, zero host imports, 100% idempotent.

import {
  COMP_BUF_PTR,
  DEC_LUT_OUT_PTR,
  DEC_PFX_OUT_PTR,
  IN_BUF_PTR,
  generateCorpus
} from "./corpus";
import {
  CODE_PTR,
  buildCanonicalTables,
  decodeWithLut15,
  decodeWithPrefixTables,
  encodeBitstream
} from "./canonical";
import {
  FREQ_PTR,
  LEN_LIMITED_PTR,
  LEN_UNCONSTR_PTR,
  MAX_BITS,
  NUM_SYMS,
  computeHistogram,
  solvePackageMerge,
  solveUnconstrainedMinHeap,
  verifyKraftSum
} from "./package_merge";

@inline
function fnv1aByte(h: u64, b: u8): u64 {
  return (h ^ <u64>b) * 1099511628211;
}

@inline
function fnv1aU32(h: u64, v: u32): u64 {
  let x = h;
  x = fnv1aByte(x, <u8>(v & 0xFF));
  x = fnv1aByte(x, <u8>((v >> 8) & 0xFF));
  x = fnv1aByte(x, <u8>((v >> 16) & 0xFF));
  x = fnv1aByte(x, <u8>((v >> 24) & 0xFF));
  return x;
}

export function benchmark(): u64 {
  let hash: u64 = 14695981039346656037;

  for (let profile: i32 = 0; profile < 5; profile++) {
    let inLen: i32 = generateCorpus(profile);
    computeHistogram(IN_BUF_PTR, inLen);

    let unconstMax: i32 = solveUnconstrainedMinHeap();
    let activeSyms: i32 = solvePackageMerge(MAX_BITS);
    let kraft: u32 = verifyKraftSum(LEN_LIMITED_PTR, activeSyms);

    // Check Kraft equality when >= 2 symbols (2^15 = 32768)
    if (activeSyms >= 2 && kraft != (<u32>1 << MAX_BITS)) {
      return 0xDEAD000100000000 | <u64>kraft;
    }

    // Check length limit enforcement and compute weighted bit costs
    let limitedCost: u32 = 0;
    let unconstrCost: u32 = 0;
    let limitedMax: i32 = 0;
    for (let s: i32 = 0; s < NUM_SYMS; s++) {
      let f: u32 = load<u32>(FREQ_PTR + <usize>(s << 2));
      let ll: i32 = <i32>load<u8>(LEN_LIMITED_PTR + <usize>s);
      let lu: i32 = <i32>load<u8>(LEN_UNCONSTR_PTR + <usize>s);
      if (ll > MAX_BITS) {
        return 0xDEAD000200000000 | <u64>ll;
      }
      if (ll > limitedMax) limitedMax = ll;
      limitedCost += f * <u32>ll;
      unconstrCost += f * <u32>lu;
    }

    buildCanonicalTables(LEN_LIMITED_PTR);

    let totalBits: i32 = encodeBitstream(IN_BUF_PTR, inLen, LEN_LIMITED_PTR, COMP_BUF_PTR);
    if (<u32>totalBits != limitedCost) {
      return 0xDEAD000300000000 | <u64>totalBits;
    }

    // Clear decode buffers before decoding
    for (let i: i32 = 0; i < inLen; i++) {
      store<u8>(DEC_LUT_OUT_PTR + <usize>i, 0xAA);
      store<u8>(DEC_PFX_OUT_PTR + <usize>i, 0x55);
    }

    let dec1: i32 = decodeWithLut15(COMP_BUF_PTR, totalBits, DEC_LUT_OUT_PTR, inLen);
    if (dec1 != inLen) {
      return 0xDEAD000400000000 | <u64>(<u32>dec1);
    }

    let dec2: i32 = decodeWithPrefixTables(COMP_BUF_PTR, totalBits, DEC_PFX_OUT_PTR, inLen);
    if (dec2 != inLen) {
      return 0xDEAD000500000000 | <u64>(<u32>dec2);
    }

    // Verify exact round-trip on both decoders
    for (let i: i32 = 0; i < inLen; i++) {
      let orig: u8 = load<u8>(IN_BUF_PTR + <usize>i);
      let d1: u8 = load<u8>(DEC_LUT_OUT_PTR + <usize>i);
      let d2: u8 = load<u8>(DEC_PFX_OUT_PTR + <usize>i);
      if (d1 != orig || d2 != orig) {
        return 0xDEAD000600000000 | <u64>i;
      }
      hash = fnv1aByte(hash, d1);
    }

    // Hash canonical codes, lengths, and compressed bitstream bytes
    for (let s: i32 = 0; s < NUM_SYMS; s++) {
      let ll: u8 = load<u8>(LEN_LIMITED_PTR + <usize>s);
      if (ll > 0) {
        hash = fnv1aByte(hash, ll);
        hash = fnv1aU32(hash, <u32>load<u16>(CODE_PTR + <usize>(s << 1)));
      }
    }
    let compBytes: i32 = (totalBits + 7) >> 3;
    for (let i: i32 = 0; i < compBytes; i++) {
      hash = fnv1aByte(hash, load<u8>(COMP_BUF_PTR + <usize>i));
    }

    hash = fnv1aU32(hash, <u32>unconstMax);
    hash = fnv1aU32(hash, <u32>limitedMax);
    hash = fnv1aU32(hash, unconstrCost);
    hash = fnv1aU32(hash, limitedCost);
    hash = fnv1aU32(hash, kraft);
  }

  return hash;
}
