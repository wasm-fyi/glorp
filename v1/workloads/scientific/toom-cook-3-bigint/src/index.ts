import {
  LIMB_MASK,
  getLimb,
  setLimb,
  zeroLimbs,
  copyLimbs,
  addUnsigned,
  subUnsigned,
  cmpUnsigned,
  schoolbookMul
} from "./bigint";
import { resetToomScratch, toom3Mul } from "./toom3";

const MAX_LIMBS: i32 = 1280; // up to 38,400 bits (~4.8 KB per operand)
const BUF_A: usize = memory.data(MAX_LIMBS * 4);
const BUF_B: usize = memory.data(MAX_LIMBS * 4);
const BUF_SUM: usize = memory.data(MAX_LIMBS * 4);
const BUF_DIFF: usize = memory.data(MAX_LIMBS * 4);
const BUF_OUT1: usize = memory.data(MAX_LIMBS * 8);
const BUF_OUT2: usize = memory.data(MAX_LIMBS * 8);
const BUF_TMP1: usize = memory.data(MAX_LIMBS * 8);
const BUF_TMP2: usize = memory.data(MAX_LIMBS * 8);

// Fast Fibonacci doubling buffers
const FIB_A: usize = memory.data(MAX_LIMBS * 4);
const FIB_B: usize = memory.data(MAX_LIMBS * 4);
const FIB_C: usize = memory.data(MAX_LIMBS * 8);
const FIB_D: usize = memory.data(MAX_LIMBS * 8);
const FIB_T: usize = memory.data(MAX_LIMBS * 8);

function fnvMixU32(h: u64, v: u32): u64 {
  for (let s: u32 = 0; s < 32; s += 8) {
    h ^= <u64>((v >> s) & 0xff);
    h *= 0x100000001b3;
  }
  return h;
}

function hashLimbs(h: u64, ptr: usize, len: i32): u64 {
  h = fnvMixU32(h, <u32>len);
  for (let i: i32 = 0; i < len; i++) {
    h = fnvMixU32(h, getLimb(ptr, i));
  }
  return h;
}

function fillRandomBigint(ptr: usize, len: i32, seed: u64): void {
  let rng = seed;
  for (let i: i32 = 0; i < len; i++) {
    rng ^= rng >> 12;
    rng ^= rng << 25;
    rng ^= rng >> 27;
    const v = <u32>((rng * 0x2545F4914F6CDD1D) >> 34) & LIMB_MASK;
    setLimb(ptr, i, v);
  }
  // Ensure MSB limb is non-zero
  setLimb(ptr, len - 1, getLimb(ptr, len - 1) | (1 << 28));
}

export function benchmark(): u64 {
  resetToomScratch();
  let digest: u64 = 0xcbf29ce484222325;

  // Phase 1: Cross-check Toom-3 against schoolbook across balanced & asymmetric sizes
  const testSizes = memory.data<i32>([
    24, 24, 25, 25, 31, 31, 37, 36, 48, 45, 64, 60, 75, 40, 96, 95, 128, 70, 145, 140
  ]);
  for (let t: i32 = 0; t < 10; t++) {
    const na = load<i32>(testSizes + <usize>(t << 3));
    const nb = load<i32>(testSizes + <usize>((t << 3) + 4));
    fillRandomBigint(BUF_A, na, 0x9E3779B97F4A7C15 + <u64>t * 17);
    fillRandomBigint(BUF_B, nb, 0xD1B54A32D192ED03 + <u64>t * 31);

    const lenSchool = schoolbookMul(BUF_A, na, BUF_B, nb, BUF_OUT1);
    const lenToom = toom3Mul(BUF_A, na, BUF_B, nb, BUF_OUT2);
    if (lenSchool != lenToom || cmpUnsigned(BUF_OUT1, lenSchool, BUF_OUT2, lenToom) != 0) {
      return 0xDEAD000100000000 | <u64>t;
    }
    digest = hashLimbs(digest, BUF_OUT2, lenToom);
  }

  // Phase 2: Multi-kilobyte Toom-3 products & difference-of-squares algebraic check
  // (A + B)*(A - B) == A^2 - B^2 at 256, 512, 768, 1024 limbs (~7.6K to 30.7K bits)
  const bigSizes = memory.data<i32>([256, 512, 768, 1024]);
  for (let s: i32 = 0; s < 4; s++) {
    const n = load<i32>(bigSizes + <usize>(s << 2));
    fillRandomBigint(BUF_A, n, 0xA0761D6478BD642F + <u64>s * 101);
    fillRandomBigint(BUF_B, n, 0xE7037ED1A0B428DB + <u64>s * 211);
    // Guarantee A > B
    if (cmpUnsigned(BUF_A, n, BUF_B, n) <= 0) {
      setLimb(BUF_A, n - 1, getLimb(BUF_A, n - 1) | (1 << 29));
      setLimb(BUF_B, n - 1, getLimb(BUF_B, n - 1) & ~(1 << 29));
    }

    const sumLen = addUnsigned(BUF_A, n, BUF_B, n, BUF_SUM);
    const diffLen = subUnsigned(BUF_A, n, BUF_B, n, BUF_DIFF);
    const lhsLen = toom3Mul(BUF_SUM, sumLen, BUF_DIFF, diffLen, BUF_OUT1);

    const a2Len = toom3Mul(BUF_A, n, BUF_A, n, BUF_TMP1);
    const b2Len = toom3Mul(BUF_B, n, BUF_B, n, BUF_TMP2);
    const rhsLen = subUnsigned(BUF_TMP1, a2Len, BUF_TMP2, b2Len, BUF_OUT2);

    if (lhsLen != rhsLen || cmpUnsigned(BUF_OUT1, lhsLen, BUF_OUT2, rhsLen) != 0) {
      return 0xDEAD000200000000 | <u64>s;
    }
    digest = hashLimbs(digest, BUF_OUT1, lhsLen);
  }

  // Phase 3: Large Fibonacci via fast-doubling with Toom-3 up to F(24576) (~17K bits)
  zeroLimbs(FIB_A, MAX_LIMBS);
  zeroLimbs(FIB_B, MAX_LIMBS);
  setLimb(FIB_A, 0, 0);
  setLimb(FIB_B, 0, 1);
  let faLen: i32 = 0;
  let fbLen: i32 = 1;

  // Target n = 24576 = 0b110000000000000
  const targetN: u32 = 24576;
  for (let bit: i32 = 14; bit >= 0; bit--) {
    // t = 2 * fb - fa
    let tLen = addUnsigned(FIB_B, fbLen, FIB_B, fbLen, FIB_T);
    tLen = subUnsigned(FIB_T, tLen, FIB_A, faLen, FIB_T);

    // c = fa * t  (F(2k))
    const cLen = toom3Mul(FIB_A, faLen, FIB_T, tLen, FIB_C);

    // d = fa^2 + fb^2  (F(2k+1))
    const fa2Len = toom3Mul(FIB_A, faLen, FIB_A, faLen, FIB_T);
    const fb2Len = toom3Mul(FIB_B, fbLen, FIB_B, fbLen, BUF_OUT1);
    const dLen = addUnsigned(FIB_T, fa2Len, BUF_OUT1, fb2Len, FIB_D);

    if (((targetN >> <u32>bit) & 1) != 0) {
      copyLimbs(FIB_A, FIB_D, dLen);
      faLen = dLen;
      fbLen = addUnsigned(FIB_C, cLen, FIB_D, dLen, FIB_B);
    } else {
      copyLimbs(FIB_A, FIB_C, cLen);
      faLen = cLen;
      copyLimbs(FIB_B, FIB_D, dLen);
      fbLen = dLen;
    }
  }
  digest = hashLimbs(digest, FIB_A, faLen);

  return digest;
}
