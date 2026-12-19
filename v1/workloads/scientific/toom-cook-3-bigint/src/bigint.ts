export const LIMB_BITS: i32 = 30;
export const LIMB_BASE: u32 = 1 << 30;
export const LIMB_MASK: u32 = LIMB_BASE - 1;
const INV3_MOD_BASE: u64 = 0x2aaaaaab;

@inline
export function getLimb(ptr: usize, idx: i32): u32 {
  return load<u32>(ptr + <usize>(idx << 2));
}

@inline
export function setLimb(ptr: usize, idx: i32, val: u32): void {
  store<u32>(ptr + <usize>(idx << 2), val);
}

export function zeroLimbs(ptr: usize, len: i32): void {
  for (let i: i32 = 0; i < len; i++) {
    setLimb(ptr, i, 0);
  }
}

export function copyLimbs(dst: usize, src: usize, len: i32): void {
  for (let i: i32 = 0; i < len; i++) {
    setLimb(dst, i, getLimb(src, i));
  }
}

export function trimLen(ptr: usize, len: i32): i32 {
  let n = len;
  while (n > 0 && getLimb(ptr, n - 1) == 0) {
    n--;
  }
  return n;
}

export function cmpUnsigned(aPtr: usize, aLen: i32, bPtr: usize, bLen: i32): i32 {
  const na = trimLen(aPtr, aLen);
  const nb = trimLen(bPtr, bLen);
  if (na != nb) return na > nb ? 1 : -1;
  for (let i: i32 = na - 1; i >= 0; i--) {
    const va = getLimb(aPtr, i);
    const vb = getLimb(bPtr, i);
    if (va != vb) return va > vb ? 1 : -1;
  }
  return 0;
}

// out = a + b, returns actual limb length (<= max(aLen, bLen) + 1)
export function addUnsigned(
  aPtr: usize,
  aLen: i32,
  bPtr: usize,
  bLen: i32,
  outPtr: usize
): i32 {
  const maxLen = aLen > bLen ? aLen : bLen;
  let carry: u32 = 0;
  for (let i: i32 = 0; i < maxLen; i++) {
    const va: u32 = i < aLen ? getLimb(aPtr, i) : 0;
    const vb: u32 = i < bLen ? getLimb(bPtr, i) : 0;
    const sum = va + vb + carry;
    setLimb(outPtr, i, sum & LIMB_MASK);
    carry = sum >> LIMB_BITS;
  }
  if (carry != 0) {
    setLimb(outPtr, maxLen, carry);
    return maxLen + 1;
  }
  return trimLen(outPtr, maxLen);
}

// Assumes a >= b. Returns actual limb length.
export function subUnsigned(
  aPtr: usize,
  aLen: i32,
  bPtr: usize,
  bLen: i32,
  outPtr: usize
): i32 {
  let borrow: i32 = 0;
  for (let i: i32 = 0; i < aLen; i++) {
    const va: i32 = <i32>getLimb(aPtr, i);
    const vb: i32 = i < bLen ? <i32>getLimb(bPtr, i) : 0;
    let diff = va - vb - borrow;
    if (diff < 0) {
      diff += <i32>LIMB_BASE;
      borrow = 1;
    } else {
      borrow = 0;
    }
    setLimb(outPtr, i, <u32>diff);
  }
  return trimLen(outPtr, aLen);
}

// out = 2 * a, returns actual limb length
export function mul2Unsigned(aPtr: usize, aLen: i32, outPtr: usize): i32 {
  let carry: u32 = 0;
  for (let i: i32 = 0; i < aLen; i++) {
    const v = (getLimb(aPtr, i) << 1) | carry;
    setLimb(outPtr, i, v & LIMB_MASK);
    carry = v >> LIMB_BITS;
  }
  if (carry != 0) {
    setLimb(outPtr, aLen, carry);
    return aLen + 1;
  }
  return trimLen(outPtr, aLen);
}

// Exact division by 2 (assumes a is even)
export function div2ExactUnsigned(aPtr: usize, aLen: i32, outPtr: usize): i32 {
  let carry: u32 = 0;
  for (let i: i32 = aLen - 1; i >= 0; i--) {
    const v = getLimb(aPtr, i);
    setLimb(outPtr, i, (v >> 1) | (carry << (LIMB_BITS - 1)));
    carry = v & 1;
  }
  return trimLen(outPtr, aLen);
}

// Exact division by 3 in base 2^30 (assumes a is divisible by 3)
export function div3ExactUnsigned(aPtr: usize, aLen: i32, outPtr: usize): i32 {
  let borrow: u64 = 0;
  for (let i: i32 = 0; i < aLen; i++) {
    const ui: u64 = <u64>getLimb(aPtr, i);
    const diff: u64 = (ui - borrow) & (<u64>LIMB_MASK);
    const qi: u64 = (diff * INV3_MOD_BASE) & (<u64>LIMB_MASK);
    setLimb(outPtr, i, <u32>qi);
    const prod: u64 = 3 * qi + borrow - ui;
    borrow = prod >> LIMB_BITS;
  }
  return trimLen(outPtr, aLen);
}

// Schoolbook unsigned multiply: out[0 .. aLen + bLen - 1]
export function schoolbookMul(
  aPtr: usize,
  aLen: i32,
  bPtr: usize,
  bLen: i32,
  outPtr: usize
): i32 {
  const outLen = aLen + bLen;
  zeroLimbs(outPtr, outLen);
  if (aLen == 0 || bLen == 0) return 0;

  for (let i: i32 = 0; i < aLen; i++) {
    const ai: u64 = <u64>getLimb(aPtr, i);
    if (ai == 0) continue;
    let carry: u64 = 0;
    for (let j: i32 = 0; j < bLen; j++) {
      const idx = i + j;
      const prod: u64 = ai * (<u64>getLimb(bPtr, j)) + (<u64>getLimb(outPtr, idx)) + carry;
      setLimb(outPtr, idx, <u32>(prod & (<u64>LIMB_MASK)));
      carry = prod >> LIMB_BITS;
    }
    let k = i + bLen;
    while (carry != 0) {
      const s: u64 = (<u64>getLimb(outPtr, k)) + carry;
      setLimb(outPtr, k, <u32>(s & (<u64>LIMB_MASK)));
      carry = s >> LIMB_BITS;
      k++;
    }
  }
  return trimLen(outPtr, outLen);
}

// Signed operations using separate sign (+1 / -1 / 0) and magnitude limb array
export function signedAdd(
  aPtr: usize,
  aLen: i32,
  aSign: i32,
  bPtr: usize,
  bLen: i32,
  bSign: i32,
  outPtr: usize
): i64 {
  // Returns packed (sign << 32) | len
  if (aSign == 0 || aLen == 0) {
    copyLimbs(outPtr, bPtr, bLen);
    return ((<i64>bSign) << 32) | <i64>bLen;
  }
  if (bSign == 0 || bLen == 0) {
    copyLimbs(outPtr, aPtr, aLen);
    return ((<i64>aSign) << 32) | <i64>aLen;
  }
  if (aSign == bSign) {
    const len = addUnsigned(aPtr, aLen, bPtr, bLen, outPtr);
    if (len == 0) return 0;
    return ((<i64>aSign) << 32) | <i64>len;
  }
  const cmp = cmpUnsigned(aPtr, aLen, bPtr, bLen);
  if (cmp == 0) return 0;
  if (cmp > 0) {
    const len = subUnsigned(aPtr, aLen, bPtr, bLen, outPtr);
    return ((<i64>aSign) << 32) | <i64>len;
  } else {
    const len = subUnsigned(bPtr, bLen, aPtr, aLen, outPtr);
    return ((<i64>bSign) << 32) | <i64>len;
  }
}
