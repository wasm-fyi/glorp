// Exact Arbitrary-Precision Signed Rational Arithmetic (Q) in pure linear memory.
// Uses a fast 64-bit exact path when operands fit in 30-bit bounds, and seamlessly
// promotes to multi-limb unsigned BigInt (base 2^32) with exact Binary GCD and
// exact long division using static zero-allocation scratch buffers so Simplex pivots
// NEVER overflow and NEVER leak scratch memory!

import { arenaAllocBytes, zeroU32 } from "./arena";

// Rational memory layout (all pointers 8-byte aligned):
// Small Rational (tag = 0, 24 bytes):
//   +0: i32 tag = 0
//   +8: i64 num (signed)
//   +16: i64 den (> 0, gcd(|num|, den) == 1)
//
// Big Rational (tag = 1, 16 + 4*(nLen + dLen) bytes):
//   +0: i32 tag = 1
//   +4: i32 sign (-1, 0, +1)
//   +8: i32 nLen (number of u32 limbs in |num|)
//   +12: i32 dLen (number of u32 limbs in den >= 1)
//   +16: u32[nLen] numLimbs (little-endian)
//   +16 + 4*nLen: u32[dLen] denLimbs (little-endian)

const SMALL_BOUND: i64 = 0x3FFF_FFFF; // 2^30 - 1; product fits in 60 bits, sum in 61 bits
const MAX_LIMBS: i32 = 128;           // up to 4096-bit exact numerators & denominators
const SCRATCH_LIMBS: i32 = 260;       // fits product of two MAX_LIMBS operands

// Static zero-allocation BigInt scratch buffers in linear memory
const SCR_AN  = memory.data(SCRATCH_LIMBS * 4);
const SCR_AD  = memory.data(SCRATCH_LIMBS * 4);
const SCR_BN  = memory.data(SCRATCH_LIMBS * 4);
const SCR_BD  = memory.data(SCRATCH_LIMBS * 4);
const SCR_T1  = memory.data(SCRATCH_LIMBS * 4);
const SCR_T2  = memory.data(SCRATCH_LIMBS * 4);
const SCR_NUM = memory.data(SCRATCH_LIMBS * 4);
const SCR_DEN = memory.data(SCRATCH_LIMBS * 4);
const SCR_GCD = memory.data(SCRATCH_LIMBS * 4);
const SCR_GU  = memory.data(SCRATCH_LIMBS * 4);
const SCR_GV  = memory.data(SCRATCH_LIMBS * 4);
const SCR_QN  = memory.data(SCRATCH_LIMBS * 4);
const SCR_QD  = memory.data(SCRATCH_LIMBS * 4);
const SCR_REM = memory.data(SCRATCH_LIMBS * 4);
const SCR_SHF = memory.data(SCRATCH_LIMBS * 4);

export let Q_ZERO: usize = 0;
export let Q_ONE: usize = 0;
export let Q_NEG_ONE: usize = 0;
export let Q_HALF: usize = 0;

export let statBigOps: u64 = 0;
export let statRatOps: u64 = 0;

export function ratInit(): void {
  statBigOps = 0;
  statRatOps = 0;
  Q_ZERO = ratAllocSmallRaw(0, 1);
  Q_ONE = ratAllocSmallRaw(1, 1);
  Q_NEG_ONE = ratAllocSmallRaw(-1, 1);
  Q_HALF = ratAllocSmallRaw(1, 2);
}

@inline
function ratAllocSmallRaw(num: i64, den: i64): usize {
  const p = arenaAllocBytes(24);
  store<i32>(p, 0);
  store<i64>(p + 8, num);
  store<i64>(p + 16, den);
  return p;
}

@inline
function absI64(x: i64): u64 {
  return x < 0 ? <u64>(-x) : <u64>x;
}

function gcdU64(a: u64, b: u64): u64 {
  while (b != 0) {
    const t = a % b;
    a = b;
    b = t;
  }
  return a;
}

export function ratFromI64(num: i64, den: i64): usize {
  if (den == 0) unreachable();
  if (num == 0) return Q_ZERO;
  if (den < 0) {
    num = -num;
    den = -den;
  }
  const g = gcdU64(absI64(num), <u64>den);
  const rn = num / <i64>g;
  const rd = den / <i64>g;
  if (rn == 1 && rd == 1) return Q_ONE;
  if (rn == -1 && rd == 1) return Q_NEG_ONE;
  return ratAllocSmallRaw(rn, rd);
}

@inline
export function ratIsZero(r: usize): bool {
  if (r == Q_ZERO) return true;
  const tag = load<i32>(r);
  if (tag == 0) return load<i64>(r + 8) == 0;
  return load<i32>(r + 4) == 0;
}

@inline
export function ratSign(r: usize): i32 {
  const tag = load<i32>(r);
  if (tag == 0) {
    const n = load<i64>(r + 8);
    return n > 0 ? 1 : (n < 0 ? -1 : 0);
  }
  return load<i32>(r + 4);
}

export function ratNeg(r: usize): usize {
  if (ratIsZero(r)) return Q_ZERO;
  const tag = load<i32>(r);
  if (tag == 0) {
    return ratAllocSmallRaw(-load<i64>(r + 8), load<i64>(r + 16));
  }
  const sign = -load<i32>(r + 4);
  const nLen = load<i32>(r + 8);
  const dLen = load<i32>(r + 12);
  const out = arenaAllocBytes(16 + (<usize>(nLen + dLen) << 2));
  store<i32>(out, 1);
  store<i32>(out + 4, sign);
  store<i32>(out + 8, nLen);
  store<i32>(out + 12, dLen);
  for (let i = 0; i < nLen + dLen; i++) {
    store<u32>(out + 16 + ((<usize>i) << 2), load<u32>(r + 16 + ((<usize>i) << 2)));
  }
  return out;
}

export function ratInv(r: usize): usize {
  if (ratIsZero(r)) unreachable();
  const tag = load<i32>(r);
  if (tag == 0) {
    let n = load<i64>(r + 8);
    let d = load<i64>(r + 16);
    if (n < 0) {
      n = -n;
      d = -d;
    }
    return ratAllocSmallRaw(d, n);
  }
  const sign = load<i32>(r + 4);
  const nLen = load<i32>(r + 8);
  const dLen = load<i32>(r + 12);
  const out = arenaAllocBytes(16 + (<usize>(nLen + dLen) << 2));
  store<i32>(out, 1);
  store<i32>(out + 4, sign);
  store<i32>(out + 8, dLen);
  store<i32>(out + 12, nLen);
  const rNum = r + 16;
  const rDen = r + 16 + ((<usize>nLen) << 2);
  const oNum = out + 16;
  const oDen = out + 16 + ((<usize>dLen) << 2);
  for (let i = 0; i < dLen; i++) store<u32>(oNum + ((<usize>i) << 2), load<u32>(rDen + ((<usize>i) << 2)));
  for (let i = 0; i < nLen; i++) store<u32>(oDen + ((<usize>i) << 2), load<u32>(rNum + ((<usize>i) << 2)));
  return out;
}

// ---- Multi-limb unsigned BigInt helpers (base 2^32, little-endian) ----

@inline
function biGet(p: usize, i: i32): u32 {
  return load<u32>(p + ((<usize>i) << 2));
}

@inline
function biSet(p: usize, i: i32, v: u32): void {
  store<u32>(p + ((<usize>i) << 2), v);
}

function biTrim(p: usize, len: i32): i32 {
  while (len > 0 && biGet(p, len - 1) == 0) len--;
  return len;
}

function biCmp(a: usize, aLen: i32, b: usize, bLen: i32): i32 {
  aLen = biTrim(a, aLen);
  bLen = biTrim(b, bLen);
  if (aLen != bLen) return aLen > bLen ? 1 : -1;
  for (let i = aLen - 1; i >= 0; i--) {
    const av = biGet(a, i);
    const bv = biGet(b, i);
    if (av != bv) return av > bv ? 1 : -1;
  }
  return 0;
}

function biCopy(dst: usize, src: usize, len: i32): void {
  for (let i = 0; i < len; i++) biSet(dst, i, biGet(src, i));
}

function biFromU64(dst: usize, v: u64): i32 {
  if (v == 0) return 0;
  const lo = <u32>(v & 0xFFFF_FFFF);
  const hi = <u32>(v >> 32);
  biSet(dst, 0, lo);
  if (hi != 0) {
    biSet(dst, 1, hi);
    return 2;
  }
  return 1;
}

let exSign: i32 = 0;
let exNLen: i32 = 0;
let exDLen: i32 = 0;

function ratExtract(r: usize, nBuf: usize, dBuf: usize): void {
  const tag = load<i32>(r);
  if (tag == 0) {
    const n = load<i64>(r + 8);
    const d = load<i64>(r + 16);
    exSign = n > 0 ? 1 : (n < 0 ? -1 : 0);
    exNLen = biFromU64(nBuf, absI64(n));
    exDLen = biFromU64(dBuf, <u64>d);
  } else {
    exSign = load<i32>(r + 4);
    exNLen = load<i32>(r + 8);
    exDLen = load<i32>(r + 12);
    if (exNLen > MAX_LIMBS || exDLen > MAX_LIMBS) unreachable();
    biCopy(nBuf, r + 16, exNLen);
    biCopy(dBuf, r + 16 + ((<usize>exNLen) << 2), exDLen);
  }
}

function biAdd(out: usize, a: usize, aLen: i32, b: usize, bLen: i32): i32 {
  const maxLen = aLen > bLen ? aLen : bLen;
  let carry: u64 = 0;
  for (let i = 0; i < maxLen; i++) {
    const av: u64 = i < aLen ? <u64>biGet(a, i) : 0;
    const bv: u64 = i < bLen ? <u64>biGet(b, i) : 0;
    const s = av + bv + carry;
    biSet(out, i, <u32>(s & 0xFFFF_FFFF));
    carry = s >> 32;
  }
  if (carry != 0) {
    biSet(out, maxLen, <u32>carry);
    return maxLen + 1;
  }
  return biTrim(out, maxLen);
}

function biSub(out: usize, a: usize, aLen: i32, b: usize, bLen: i32): i32 {
  let borrow: i64 = 0;
  for (let i = 0; i < aLen; i++) {
    const av: i64 = <i64>biGet(a, i);
    const bv: i64 = i < bLen ? <i64>biGet(b, i) : 0;
    let diff = av - bv - borrow;
    if (diff < 0) {
      diff += (<i64>1) << 32;
      borrow = 1;
    } else {
      borrow = 0;
    }
    biSet(out, i, <u32>diff);
  }
  return biTrim(out, aLen);
}

function biMul(out: usize, a: usize, aLen: i32, b: usize, bLen: i32): i32 {
  if (aLen == 0 || bLen == 0) return 0;
  const outLen = aLen + bLen;
  if (outLen >= SCRATCH_LIMBS) unreachable();
  zeroU32(out, outLen);
  for (let i = 0; i < aLen; i++) {
    const av: u64 = <u64>biGet(a, i);
    let carry: u64 = 0;
    for (let j = 0; j < bLen; j++) {
      const prod = av * (<u64>biGet(b, j)) + (<u64>biGet(out, i + j)) + carry;
      biSet(out, i + j, <u32>(prod & 0xFFFF_FFFF));
      carry = prod >> 32;
    }
    biSet(out, i + bLen, <u32>carry);
  }
  return biTrim(out, outLen);
}

function biShr1(p: usize, len: i32): i32 {
  let carry: u32 = 0;
  for (let i = len - 1; i >= 0; i--) {
    const v = biGet(p, i);
    biSet(p, i, (v >> 1) | (carry << 31));
    carry = v & 1;
  }
  return biTrim(p, len);
}

function biShlBits(out: usize, a: usize, aLen: i32, shift: i32): i32 {
  if (aLen == 0) return 0;
  const wordShift = shift >> 5;
  const bitShift = shift & 31;
  const outLen = aLen + wordShift + 1;
  if (outLen >= SCRATCH_LIMBS) unreachable();
  zeroU32(out, outLen);
  if (bitShift == 0) {
    for (let i = 0; i < aLen; i++) biSet(out, i + wordShift, biGet(a, i));
  } else {
    let carry: u32 = 0;
    for (let i = 0; i < aLen; i++) {
      const v = biGet(a, i);
      biSet(out, i + wordShift, (v << bitShift) | carry);
      carry = v >> (32 - bitShift);
    }
    if (carry != 0) biSet(out, aLen + wordShift, carry);
  }
  return biTrim(out, outLen);
}

function biBitLen(a: usize, aLen: i32): i32 {
  aLen = biTrim(a, aLen);
  if (aLen == 0) return 0;
  const top = biGet(a, aLen - 1);
  return (aLen - 1) * 32 + (32 - <i32>clz<u32>(top));
}

// Binary Stein GCD using static SCR_GU / SCR_GV (zero arena allocation!)
function biGcd(out: usize, aSrc: usize, aLenIn: i32, bSrc: usize, bLenIn: i32): i32 {
  let aLen = biTrim(aSrc, aLenIn);
  let bLen = biTrim(bSrc, bLenIn);
  if (aLen == 0) {
    biCopy(out, bSrc, bLen);
    return bLen;
  }
  if (bLen == 0) {
    biCopy(out, aSrc, aLen);
    return aLen;
  }

  biCopy(SCR_GU, aSrc, aLen);
  biCopy(SCR_GV, bSrc, bLen);

  let k: i32 = 0;
  while (((biGet(SCR_GU, 0) | biGet(SCR_GV, 0)) & 1) == 0) {
    aLen = biShr1(SCR_GU, aLen);
    bLen = biShr1(SCR_GV, bLen);
    k++;
  }
  while ((biGet(SCR_GU, 0) & 1) == 0) {
    aLen = biShr1(SCR_GU, aLen);
  }

  while (bLen > 0) {
    while ((biGet(SCR_GV, 0) & 1) == 0) {
      bLen = biShr1(SCR_GV, bLen);
    }
    if (biCmp(SCR_GU, aLen, SCR_GV, bLen) > 0) {
      const swapL = aLen > bLen ? aLen : bLen;
      for (let i = 0; i < swapL; i++) {
        const tu = i < aLen ? biGet(SCR_GU, i) : 0;
        const tv = i < bLen ? biGet(SCR_GV, i) : 0;
        biSet(SCR_GU, i, tv);
        biSet(SCR_GV, i, tu);
      }
      const tl = aLen;
      aLen = bLen;
      bLen = tl;
    }
    bLen = biSub(SCR_GV, SCR_GV, bLen, SCR_GU, aLen);
  }

  return biShlBits(out, SCR_GU, aLen, k);
}

// Exact binary long division using static SCR_REM / SCR_SHF (zero arena allocation!)
function biDiv(qOut: usize, aSrc: usize, aLenIn: i32, bSrc: usize, bLenIn: i32): i32 {
  const aLen = biTrim(aSrc, aLenIn);
  const bLen = biTrim(bSrc, bLenIn);
  if (bLen == 0) unreachable();
  if (biCmp(aSrc, aLen, bSrc, bLen) < 0) return 0;

  if (bLen == 1) {
    const d: u64 = <u64>biGet(bSrc, 0);
    let rem: u64 = 0;
    for (let i = aLen - 1; i >= 0; i--) {
      const cur = (rem << 32) | (<u64>biGet(aSrc, i));
      biSet(qOut, i, <u32>(cur / d));
      rem = cur % d;
    }
    return biTrim(qOut, aLen);
  }

  const aBits = biBitLen(aSrc, aLen);
  const bBits = biBitLen(bSrc, bLen);
  const shiftMax = aBits - bBits;
  const qWords = (shiftMax >> 5) + 1;
  zeroU32(qOut, qWords);

  biCopy(SCR_REM, aSrc, aLen);
  let remLen = aLen;
  let shLen = biShlBits(SCR_SHF, bSrc, bLen, shiftMax);

  for (let bit = shiftMax; bit >= 0; bit--) {
    if (biCmp(SCR_REM, remLen, SCR_SHF, shLen) >= 0) {
      remLen = biSub(SCR_REM, SCR_REM, remLen, SCR_SHF, shLen);
      const wIdx = bit >> 5;
      const bIdx = bit & 31;
      biSet(qOut, wIdx, biGet(qOut, wIdx) | ((<u32>1) << bIdx));
    }
    if (bit > 0) {
      shLen = biShr1(SCR_SHF, shLen);
    }
  }

  return biTrim(qOut, qWords);
}

// Reduce (sign, numPtr, denPtr) via exact GCD and allocate ONLY the final compact Rational in arena!
function ratPackReduced(sign: i32, numPtr: usize, nLenIn: i32, denPtr: usize, dLenIn: i32): usize {
  let nLen = biTrim(numPtr, nLenIn);
  let dLen = biTrim(denPtr, dLenIn);
  if (sign == 0 || nLen == 0) return Q_ZERO;

  const gLen = biGcd(SCR_GCD, numPtr, nLen, denPtr, dLen);
  let rnPtr = numPtr;
  let rdPtr = denPtr;
  if (!(gLen == 1 && biGet(SCR_GCD, 0) == 1)) {
    nLen = biDiv(SCR_QN, numPtr, nLen, SCR_GCD, gLen);
    dLen = biDiv(SCR_QD, denPtr, dLen, SCR_GCD, gLen);
    rnPtr = SCR_QN;
    rdPtr = SCR_QD;
  }

  // Demote to Small Rational whenever reduced num & den fit in 62 unsigned bits
  const nBits = biBitLen(rnPtr, nLen);
  const dBits = biBitLen(rdPtr, dLen);
  if (nBits <= 62 && dBits <= 62) {
    let nVal: u64 = <u64>biGet(rnPtr, 0);
    if (nLen == 2) nVal |= (<u64>biGet(rnPtr, 1)) << 32;
    let dVal: u64 = <u64>biGet(rdPtr, 0);
    if (dLen == 2) dVal |= (<u64>biGet(rdPtr, 1)) << 32;
    const sn: i64 = sign < 0 ? -(<i64>nVal) : <i64>nVal;
    const sd: i64 = <i64>dVal;
    if (sn == 1 && sd == 1) return Q_ONE;
    if (sn == -1 && sd == 1) return Q_NEG_ONE;
    return ratAllocSmallRaw(sn, sd);
  }

  if (nLen > MAX_LIMBS || dLen > MAX_LIMBS) unreachable();
  const out = arenaAllocBytes(16 + (<usize>(nLen + dLen) << 2));
  store<i32>(out, 1);
  store<i32>(out + 4, sign);
  store<i32>(out + 8, nLen);
  store<i32>(out + 12, dLen);
  biCopy(out + 16, rnPtr, nLen);
  biCopy(out + 16 + ((<usize>nLen) << 2), rdPtr, dLen);
  return out;
}

// ---- Public Rational Arithmetic ----

export function ratCmp(a: usize, b: usize): i32 {
  if (a == b) return 0;
  const sa = ratSign(a);
  const sb = ratSign(b);
  if (sa != sb) return sa > sb ? 1 : -1;
  if (sa == 0) return 0;

  if (load<i32>(a) == 0 && load<i32>(b) == 0) {
    const an = load<i64>(a + 8);
    const ad = load<i64>(a + 16);
    const bn = load<i64>(b + 8);
    const bd = load<i64>(b + 16);
    if (
      absI64(an) <= <u64>SMALL_BOUND &&
      <u64>ad <= <u64>SMALL_BOUND &&
      absI64(bn) <= <u64>SMALL_BOUND &&
      <u64>bd <= <u64>SMALL_BOUND
    ) {
      const lhs = an * bd;
      const rhs = bn * ad;
      return lhs > rhs ? 1 : (lhs < rhs ? -1 : 0);
    }
  }

  statBigOps++;
  ratExtract(a, SCR_AN, SCR_AD);
  const anL = exNLen;
  const adL = exDLen;
  ratExtract(b, SCR_BN, SCR_BD);
  const bnL = exNLen;
  const bdL = exDLen;

  const p1L = biMul(SCR_T1, SCR_AN, anL, SCR_BD, bdL);
  const p2L = biMul(SCR_T2, SCR_BN, bnL, SCR_AD, adL);
  const magCmp = biCmp(SCR_T1, p1L, SCR_T2, p2L);
  return sa > 0 ? magCmp : -magCmp;
}

export function ratAdd(a: usize, b: usize): usize {
  statRatOps++;
  if (ratIsZero(a)) return b;
  if (ratIsZero(b)) return a;

  if (load<i32>(a) == 0 && load<i32>(b) == 0) {
    const an = load<i64>(a + 8);
    const ad = load<i64>(a + 16);
    const bn = load<i64>(b + 8);
    const bd = load<i64>(b + 16);
    if (
      absI64(an) <= <u64>SMALL_BOUND &&
      <u64>ad <= <u64>SMALL_BOUND &&
      absI64(bn) <= <u64>SMALL_BOUND &&
      <u64>bd <= <u64>SMALL_BOUND
    ) {
      return ratFromI64(an * bd + bn * ad, ad * bd);
    }
  }

  statBigOps++;
  ratExtract(a, SCR_AN, SCR_AD);
  const sa = exSign;
  const anL = exNLen;
  const adL = exDLen;
  ratExtract(b, SCR_BN, SCR_BD);
  const sb = exSign;
  const bnL = exNLen;
  const bdL = exDLen;

  const t1L = biMul(SCR_T1, SCR_AN, anL, SCR_BD, bdL);
  const t2L = biMul(SCR_T2, SCR_BN, bnL, SCR_AD, adL);
  const denL = biMul(SCR_DEN, SCR_AD, adL, SCR_BD, bdL);

  let numL: i32 = 0;
  let sign: i32 = 0;
  if (sa == sb) {
    numL = biAdd(SCR_NUM, SCR_T1, t1L, SCR_T2, t2L);
    sign = sa;
  } else {
    const c = biCmp(SCR_T1, t1L, SCR_T2, t2L);
    if (c == 0) return Q_ZERO;
    if (c > 0) {
      numL = biSub(SCR_NUM, SCR_T1, t1L, SCR_T2, t2L);
      sign = sa;
    } else {
      numL = biSub(SCR_NUM, SCR_T2, t2L, SCR_T1, t1L);
      sign = sb;
    }
  }

  return ratPackReduced(sign, SCR_NUM, numL, SCR_DEN, denL);
}

export function ratSub(a: usize, b: usize): usize {
  if (ratIsZero(b)) return a;
  if (ratIsZero(a)) return ratNeg(b);
  return ratAdd(a, ratNeg(b));
}

export function ratMul(a: usize, b: usize): usize {
  statRatOps++;
  if (ratIsZero(a) || ratIsZero(b)) return Q_ZERO;
  if (a == Q_ONE) return b;
  if (b == Q_ONE) return a;
  if (a == Q_NEG_ONE) return ratNeg(b);
  if (b == Q_NEG_ONE) return ratNeg(a);

  if (load<i32>(a) == 0 && load<i32>(b) == 0) {
    const an = load<i64>(a + 8);
    const ad = load<i64>(a + 16);
    const bn = load<i64>(b + 8);
    const bd = load<i64>(b + 16);
    if (
      absI64(an) <= <u64>SMALL_BOUND &&
      <u64>ad <= <u64>SMALL_BOUND &&
      absI64(bn) <= <u64>SMALL_BOUND &&
      <u64>bd <= <u64>SMALL_BOUND
    ) {
      return ratFromI64(an * bn, ad * bd);
    }
  }

  statBigOps++;
  ratExtract(a, SCR_AN, SCR_AD);
  const sa = exSign;
  const anL = exNLen;
  const adL = exDLen;
  ratExtract(b, SCR_BN, SCR_BD);
  const sb = exSign;
  const bnL = exNLen;
  const bdL = exDLen;

  const numL = biMul(SCR_NUM, SCR_AN, anL, SCR_BN, bnL);
  const denL = biMul(SCR_DEN, SCR_AD, adL, SCR_BD, bdL);
  return ratPackReduced(sa * sb, SCR_NUM, numL, SCR_DEN, denL);
}

export function ratDiv(a: usize, b: usize): usize {
  if (ratIsZero(b)) unreachable();
  if (ratIsZero(a)) return Q_ZERO;
  return ratMul(a, ratInv(b));
}

export function ratHash(r: usize): u64 {
  const tag = load<i32>(r);
  if (tag == 0) {
    const n = <u64>load<i64>(r + 8);
    const d = <u64>load<i64>(r + 16);
    return (n * 0x9e3779b97f4a7c15) ^ (d * 0xbf58476d1ce4e5b9);
  }
  let h: u64 = (<u64>(load<i32>(r + 4) + 2)) * 0x94d049bb133111eb;
  const nLen = load<i32>(r + 8);
  const dLen = load<i32>(r + 12);
  h ^= (<u64>nLen << 32) | <u64>dLen;
  for (let i = 0; i < nLen + dLen; i++) {
    h = (h ^ (<u64>load<u32>(r + 16 + ((<usize>i) << 2)))) * 0x100000001b3;
  }
  return h;
}
