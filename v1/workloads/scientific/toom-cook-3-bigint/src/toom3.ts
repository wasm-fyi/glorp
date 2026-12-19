import {
  LIMB_BITS,
  LIMB_MASK,
  getLimb,
  setLimb,
  zeroLimbs,
  copyLimbs,
  trimLen,
  addUnsigned,
  mul2Unsigned,
  div2ExactUnsigned,
  div3ExactUnsigned,
  schoolbookMul,
  signedAdd
} from "./bigint";

const TOOM3_THRESHOLD: i32 = 24;
const SCRATCH_SIZE: usize = 524288;
const SCRATCH_BASE: usize = memory.data(SCRATCH_SIZE);
let scratchTop: usize = SCRATCH_BASE;

export function resetToomScratch(): void {
  scratchTop = SCRATCH_BASE;
}

@inline
function allocLimbs(n: i32): usize {
  const ptr = scratchTop;
  scratchTop += <usize>(n << 2);
  return ptr;
}

@inline
function unpackSign(packed: i64): i32 {
  return <i32>(packed >> 32);
}

@inline
function unpackLen(packed: i64): i32 {
  return <i32>(packed & 0x7FFFFFFF);
}

// Accumulates (sign * val[0..len-1]) * B^(shift) into signed accumulator or unsigned out
// For Toom-3 recomposition, add shifted positive/negative coefficients into out[0..outCap-1]
function addShiftedSigned(
  outPtr: usize,
  outCap: i32,
  cPtr: usize,
  cLen: i32,
  cSign: i32,
  shift: i32
): void {
  if (cSign == 0 || cLen == 0) return;
  if (cSign > 0) {
    let carry: i64 = 0;
    for (let i: i32 = 0; i < cLen; i++) {
      const idx = shift + i;
      const sum = <i64>getLimb(outPtr, idx) + <i64>getLimb(cPtr, i) + carry;
      setLimb(outPtr, idx, <u32>(sum & <i64>LIMB_MASK));
      carry = sum >> LIMB_BITS;
    }
    let idx = shift + cLen;
    while (carry != 0 && idx < outCap) {
      const sum = <i64>getLimb(outPtr, idx) + carry;
      setLimb(outPtr, idx, <u32>(sum & <i64>LIMB_MASK));
      carry = sum >> LIMB_BITS;
      idx++;
    }
  } else {
    let borrow: i64 = 0;
    for (let i: i32 = 0; i < cLen; i++) {
      const idx = shift + i;
      let diff = <i64>getLimb(outPtr, idx) - <i64>getLimb(cPtr, i) - borrow;
      if (diff < 0) {
        const k = (-diff + <i64>LIMB_MASK) >> LIMB_BITS;
        diff += k << LIMB_BITS;
        borrow = k;
      } else {
        borrow = 0;
      }
      setLimb(outPtr, idx, <u32>diff);
    }
    let idx = shift + cLen;
    while (borrow != 0 && idx < outCap) {
      let diff = <i64>getLimb(outPtr, idx) - borrow;
      if (diff < 0) {
        diff += <i64>(1 << LIMB_BITS);
        borrow = 1;
      } else {
        borrow = 0;
      }
      setLimb(outPtr, idx, <u32>diff);
      idx++;
    }
  }
}

export function toom3Mul(
  aPtr: usize,
  aLenIn: i32,
  bPtr: usize,
  bLenIn: i32,
  outPtr: usize
): i32 {
  let aLen = trimLen(aPtr, aLenIn);
  let bLen = trimLen(bPtr, bLenIn);
  if (aLen == 0 || bLen == 0) return 0;

  if (aLen < bLen) {
    return toom3Mul(bPtr, bLen, aPtr, aLen, outPtr);
  }

  if (bLen < TOOM3_THRESHOLD) {
    return schoolbookMul(aPtr, aLen, bPtr, bLen, outPtr);
  }

  // Handle unbalanced operands (aLen > 2 * bLen) by slicing A in bLen chunks
  if (aLen > 2 * bLen) {
    const outCap = aLen + bLen;
    zeroLimbs(outPtr, outCap);
    const saved = scratchTop;
    const prodPtr = allocLimbs(2 * bLen + 2);
    let offset: i32 = 0;
    while (offset < aLen) {
      const chunk = aLen - offset < bLen ? aLen - offset : bLen;
      const pLen = toom3Mul(aPtr + <usize>(offset << 2), chunk, bPtr, bLen, prodPtr);
      addShiftedSigned(outPtr, outCap, prodPtr, pLen, 1, offset);
      offset += bLen;
    }
    scratchTop = saved;
    return trimLen(outPtr, outCap);
  }

  // Balanced Toom-3: split into 3 parts of k limbs
  const k = (aLen + 2) / 3;
  const a0Len = trimLen(aPtr, aLen < k ? aLen : k);
  const a1Rem = aLen > k ? aLen - k : 0;
  const a1Len = trimLen(aPtr + <usize>(k << 2), a1Rem < k ? a1Rem : k);
  const a2Len = aLen > 2 * k ? trimLen(aPtr + <usize>((2 * k) << 2), aLen - 2 * k) : 0;

  const b0Len = trimLen(bPtr, bLen < k ? bLen : k);
  const b1Rem = bLen > k ? bLen - k : 0;
  const b1Len = trimLen(bPtr + <usize>(k << 2), b1Rem < k ? b1Rem : k);
  const b2Len = bLen > 2 * k ? trimLen(bPtr + <usize>((2 * k) << 2), bLen - 2 * k) : 0;

  if (a2Len == 0 || b2Len == 0) {
    return schoolbookMul(aPtr, aLen, bPtr, bLen, outPtr);
  }

  const a0Ptr = aPtr;
  const a1Ptr = aPtr + <usize>(k << 2);
  const a2Ptr = aPtr + <usize>((2 * k) << 2);

  const b0Ptr = bPtr;
  const b1Ptr = bPtr + <usize>(k << 2);
  const b2Ptr = bPtr + <usize>((2 * k) << 2);

  const savedSp = scratchTop;
  const evCap = k + 2;
  const prodCap = 2 * evCap + 2;

  // Evaluate A at {0, 1, -1, -2, inf}
  const aEven = allocLimbs(evCap);
  const aEvenLen = addUnsigned(a0Ptr, a0Len, a2Ptr, a2Len, aEven);

  const ap1 = allocLimbs(evCap);
  const ap1Len = addUnsigned(aEven, aEvenLen, a1Ptr, a1Len, ap1);

  const am1 = allocLimbs(evCap);
  const am1Packed = signedAdd(aEven, aEvenLen, 1, a1Ptr, a1Len, -1, am1);
  const am1Sign = unpackSign(am1Packed);
  const am1Len = unpackLen(am1Packed);

  const tmpA = allocLimbs(evCap);
  const tmpAPacked = signedAdd(am1, am1Len, am1Sign, a2Ptr, a2Len, 1, tmpA);
  const tmp2A = allocLimbs(evCap);
  const tmp2ALen = mul2Unsigned(tmpA, unpackLen(tmpAPacked), tmp2A);
  const tmp2ASign = unpackSign(tmpAPacked);
  const am2 = allocLimbs(evCap);
  const am2Packed = signedAdd(tmp2A, tmp2ALen, tmp2ASign, a0Ptr, a0Len, -1, am2);
  const am2Sign = unpackSign(am2Packed);
  const am2Len = unpackLen(am2Packed);

  // Evaluate B at {0, 1, -1, -2, inf}
  const bEven = allocLimbs(evCap);
  const bEvenLen = addUnsigned(b0Ptr, b0Len, b2Ptr, b2Len, bEven);

  const bp1 = allocLimbs(evCap);
  const bp1Len = addUnsigned(bEven, bEvenLen, b1Ptr, b1Len, bp1);

  const bm1 = allocLimbs(evCap);
  const bm1Packed = signedAdd(bEven, bEvenLen, 1, b1Ptr, b1Len, -1, bm1);
  const bm1Sign = unpackSign(bm1Packed);
  const bm1Len = unpackLen(bm1Packed);

  const tmpB = allocLimbs(evCap);
  const tmpBPacked = signedAdd(bm1, bm1Len, bm1Sign, b2Ptr, b2Len, 1, tmpB);
  const tmp2B = allocLimbs(evCap);
  const tmp2BLen = mul2Unsigned(tmpB, unpackLen(tmpBPacked), tmp2B);
  const tmp2BSign = unpackSign(tmpBPacked);
  const bm2 = allocLimbs(evCap);
  const bm2Packed = signedAdd(tmp2B, tmp2BLen, tmp2BSign, b0Ptr, b0Len, -1, bm2);
  const bm2Sign = unpackSign(bm2Packed);
  const bm2Len = unpackLen(bm2Packed);

  // 5 recursive pointwise products
  const r0 = allocLimbs(prodCap);
  const r0Len = toom3Mul(a0Ptr, a0Len, b0Ptr, b0Len, r0);
  const r0Sign: i32 = r0Len > 0 ? 1 : 0;

  const r1 = allocLimbs(prodCap);
  const r1Len = toom3Mul(ap1, ap1Len, bp1, bp1Len, r1);
  const r1Sign: i32 = r1Len > 0 ? 1 : 0;

  const rm1 = allocLimbs(prodCap);
  let rm1Len: i32 = 0;
  let rm1Sign: i32 = 0;
  if (am1Sign != 0 && bm1Sign != 0) {
    rm1Len = toom3Mul(am1, am1Len, bm1, bm1Len, rm1);
    rm1Sign = rm1Len > 0 ? am1Sign * bm1Sign : 0;
  }

  const rm2 = allocLimbs(prodCap);
  let rm2Len: i32 = 0;
  let rm2Sign: i32 = 0;
  if (am2Sign != 0 && bm2Sign != 0) {
    rm2Len = toom3Mul(am2, am2Len, bm2, bm2Len, rm2);
    rm2Sign = rm2Len > 0 ? am2Sign * bm2Sign : 0;
  }

  const rinf = allocLimbs(prodCap);
  const rinfLen = toom3Mul(a2Ptr, a2Len, b2Ptr, b2Len, rinf);
  const rinfSign: i32 = rinfLen > 0 ? 1 : 0;

  // Bodrato-Zanoni exact interpolation
  const tA = allocLimbs(prodCap);
  const tB = allocLimbs(prodCap);
  const c1Buf = allocLimbs(prodCap);
  const c2Buf = allocLimbs(prodCap);
  const c3Buf = allocLimbs(prodCap);

  // 1. r3 = (rm2 - r1) / 3
  const p_rm2_r1 = signedAdd(rm2, rm2Len, rm2Sign, r1, r1Len, -r1Sign, tA);
  let r3Sign = unpackSign(p_rm2_r1);
  let r3Len = div3ExactUnsigned(tA, unpackLen(p_rm2_r1), c3Buf);
  if (r3Len == 0) r3Sign = 0;

  // 2. r1_s = (r1 - rm1) / 2
  const p_r1_rm1 = signedAdd(r1, r1Len, r1Sign, rm1, rm1Len, -rm1Sign, tA);
  let r1sSign = unpackSign(p_r1_rm1);
  let r1sLen = div2ExactUnsigned(tA, unpackLen(p_r1_rm1), c1Buf);
  if (r1sLen == 0) r1sSign = 0;

  // 3. r2 = rm1 - r0
  const p_rm1_r0 = signedAdd(rm1, rm1Len, rm1Sign, r0, r0Len, -r0Sign, c2Buf);
  let r2Sign = unpackSign(p_rm1_r0);
  let r2Len = unpackLen(p_rm1_r0);

  // 4. c3 = (r2 - r3) / 2 + 2 * rinf
  const p_r2_r3 = signedAdd(c2Buf, r2Len, r2Sign, c3Buf, r3Len, -r3Sign, tA);
  const halfR2R3Sign = unpackSign(p_r2_r3);
  const halfR2R3Len = div2ExactUnsigned(tA, unpackLen(p_r2_r3), tB);
  const twoRinfLen = mul2Unsigned(rinf, rinfLen, tA);
  const p_c3 = signedAdd(tB, halfR2R3Len, halfR2R3Len > 0 ? halfR2R3Sign : 0, tA, twoRinfLen, twoRinfLen > 0 ? rinfSign : 0, c3Buf);
  r3Sign = unpackSign(p_c3);
  r3Len = unpackLen(p_c3);

  // 5. c2 = r2 + r1_s - rinf
  const p_r2_r1s = signedAdd(c2Buf, r2Len, r2Sign, c1Buf, r1sLen, r1sSign, tA);
  const p_c2 = signedAdd(tA, unpackLen(p_r2_r1s), unpackSign(p_r2_r1s), rinf, rinfLen, -rinfSign, c2Buf);
  r2Sign = unpackSign(p_c2);
  r2Len = unpackLen(p_c2);

  // 6. c1 = r1_s - c3
  const p_c1 = signedAdd(c1Buf, r1sLen, r1sSign, c3Buf, r3Len, -r3Sign, tA);
  const c1Sign = unpackSign(p_c1);
  const c1Len = unpackLen(p_c1);
  copyLimbs(c1Buf, tA, c1Len);

  // Recompose: r0 + c1*B^k + c2*B^(2k) + c3*B^(3k) + rinf*B^(4k)
  const outCap = aLen + bLen;
  zeroLimbs(outPtr, outCap);
  addShiftedSigned(outPtr, outCap, r0, r0Len, r0Sign, 0);
  addShiftedSigned(outPtr, outCap, c1Buf, c1Len, c1Sign, k);
  addShiftedSigned(outPtr, outCap, c2Buf, r2Len, r2Sign, 2 * k);
  addShiftedSigned(outPtr, outCap, c3Buf, r3Len, r3Sign, 3 * k);
  addShiftedSigned(outPtr, outCap, rinf, rinfLen, rinfSign, 4 * k);

  scratchTop = savedSp;
  return trimLen(outPtr, outCap);
}
