// Correctly-rounded 256-bit software floating-point core arithmetic (RN: round-to-nearest-even).
import {
  FLAG_INF,
  FLAG_NAN,
  FLAG_NORMAL,
  FLAG_ZERO,
  MPFR_LIMBS,
  SCRATCH_A_PTR,
  SCRATCH_B_PTR,
  SCRATCH_PROD_PTR,
  SCRATCH_QUOT_PTR,
  SCRATCH_REM_PTR,
  slotPtr,
} from "./arena";
import { mpfrFindMsbLimb, simdLimbsIsZero } from "./simd_limbs";

export function getSign(slot: i32): i32 {
  return load<i32>(slotPtr(slot));
}
export function setSign(slot: i32, s: i32): void {
  store<i32>(slotPtr(slot), s & 1);
}
export function getFlags(slot: i32): i32 {
  return load<i32>(slotPtr(slot) + 4);
}
export function setFlags(slot: i32, f: i32): void {
  store<i32>(slotPtr(slot) + 4, f);
}
export function getExp(slot: i32): i32 {
  return load<i32>(slotPtr(slot) + 8);
}
export function setExp(slot: i32, e: i32): void {
  store<i32>(slotPtr(slot) + 8, e);
}
export function getLimb(slot: i32, idx: i32): u32 {
  return load<u32>(slotPtr(slot) + 16 + <usize>(idx << 2));
}
export function setLimb(slot: i32, idx: i32, v: u32): void {
  store<u32>(slotPtr(slot) + 16 + <usize>(idx << 2), v);
}

export function mpfrSetZero(dst: i32, sign: i32 = 0): void {
  const p = slotPtr(dst);
  memory.fill(p, 0, 48);
  store<i32>(p, sign & 1);
  store<i32>(p + 4, FLAG_ZERO);
}

export function mpfrCopy(dst: i32, src: i32): void {
  if (dst == src) return;
  memory.copy(slotPtr(dst), slotPtr(src), 48);
}

export function mpfrNeg(dst: i32, src: i32): void {
  mpfrCopy(dst, src);
  setSign(dst, getSign(dst) ^ 1);
}

export function mpfrAbs(dst: i32, src: i32): void {
  mpfrCopy(dst, src);
  setSign(dst, 0);
}

export function mpfrFromI64(dst: i32, val: i64): void {
  if (val == 0) {
    mpfrSetZero(dst, 0);
    return;
  }
  let sign: i32 = 0;
  let mag: u64;
  if (val < 0) {
    sign = 1;
    mag = <u64>(-val);
  } else {
    mag = <u64>val;
  }
  const lz = <i32>clz<u64>(mag);
  const norm = mag << <u64>lz;
  const p = slotPtr(dst);
  memory.fill(p, 0, 48);
  store<i32>(p, sign);
  store<i32>(p + 4, FLAG_NORMAL);
  store<i32>(p + 8, 64 - lz);
  store<u32>(p + 16 + 24, <u32>norm);
  store<u32>(p + 16 + 28, <u32>(norm >> 32));
}

export function mpfrFromF64(dst: i32, val: f64): void {
  if (val == 0.0) {
    mpfrSetZero(dst, val < 0.0 ? 1 : 0);
    return;
  }
  const bits = reinterpret<u64>(val);
  const sign = <i32>((bits >> 63) & 1);
  const rawExp = <i32>((bits >> 52) & 0x7FF);
  const frac = bits & ((<u64>1 << 52) - 1);
  if (rawExp == 0x7FF) {
    mpfrSetZero(dst, sign);
    setFlags(dst, frac != 0 ? FLAG_NAN : FLAG_INF);
    return;
  }
  const p = slotPtr(dst);
  memory.fill(p, 0, 48);
  store<i32>(p, sign);
  store<i32>(p + 4, FLAG_NORMAL);

  let mant: u64;
  let exp2: i32;
  if (rawExp == 0) {
    // subnormal
    const lz = <i32>clz<u64>(frac);
    mant = frac << <u64>lz;
    exp2 = 1 - 1023 - (lz - 11) + 1;
  } else {
    mant = ((<u64>1 << 52) | frac) << 11; // bit 63 = 1
    exp2 = rawExp - 1023 + 1;
  }
  store<i32>(p + 8, exp2);
  store<u32>(p + 16 + 24, <u32>mant);
  store<u32>(p + 16 + 28, <u32>(mant >> 32));
}

export function mpfrToF64(src: i32): f64 {
  const fl = getFlags(src);
  if (fl == FLAG_ZERO) return 0.0;
  if (fl != FLAG_NORMAL) return getSign(src) != 0 ? -Infinity : Infinity;
  const hi = (<u64>getLimb(src, 7) << 32) | <u64>getLimb(src, 6);
  const frac = (hi >> 11) & ((<u64>1 << 52) - 1);
  const exp2 = getExp(src) - 1 + 1023;
  if (exp2 <= 0) return 0.0;
  if (exp2 >= 0x7FF) return getSign(src) != 0 ? -Infinity : Infinity;
  const bits = (<u64>getSign(src) << 63) | (<u64>exp2 << 52) | frac;
  return reinterpret<f64>(bits);
}

/**
 * Normalizes and rounds-to-nearest-even a multi-limb buffer `bufPtr` of `nLimbs` words
 * whose value is `buf * 2^(baseExp - nLimbs * 32)` plus external `sticky`.
 * Specifically, if MSB is at limb index `nLimbs - 1`, bit 31, then value = 0.m * 2^baseExp.
 */
function normalizeAndRound(
  dst: i32,
  sign: i32,
  baseExp: i32,
  bufPtr: usize,
  nLimbs: i32,
  extSticky: u32
): void {
  const top = mpfrFindMsbLimb(bufPtr, nLimbs);
  if (top < 0) {
    mpfrSetZero(dst, sign);
    return;
  }

  const topWord = load<u32>(bufPtr + <usize>(top << 2));
  const lz = <i32>clz<u32>(topWord);
  // Shift distance left in bits to put MSB at (nLimbs - 1, bit 31)
  const wordDrop = (nLimbs - 1) - top;
  const bitShift = wordDrop * 32 + lz;
  const finalExp = baseExp - bitShift;

  const p = slotPtr(dst);
  memory.fill(p, 0, 48);
  store<i32>(p, sign & 1);
  store<i32>(p + 4, FLAG_NORMAL);
  store<i32>(p + 8, finalExp);

  // Extract 8 output limbs starting from (top - 7 .. top) shifted left by `lz`
  for (let i: i32 = 0; i < 8; i++) {
    const srcIdx = top - (7 - i);
    let w: u32 = 0;
    if (srcIdx >= 0) {
      w = load<u32>(bufPtr + <usize>(srcIdx << 2)) << <u32>lz;
    }
    if (lz > 0 && srcIdx - 1 >= 0) {
      w |= load<u32>(bufPtr + <usize>((srcIdx - 1) << 2)) >> <u32>(32 - lz);
    }
    store<u32>(p + 16 + <usize>(i << 2), w);
  }

  // Guard bit is the bit immediately below limb[0] bit 0
  const gIdx = top - 8;
  let guardBit: u32 = 0;
  let remSticky: u32 = extSticky;
  if (gIdx >= 0) {
    let gw = load<u32>(bufPtr + <usize>(gIdx << 2)) << <u32>lz;
    if (lz > 0 && gIdx - 1 >= 0) {
      gw |= load<u32>(bufPtr + <usize>((gIdx - 1) << 2)) >> <u32>(32 - lz);
    }
    guardBit = (gw >> 31) & 1;
    remSticky |= gw & 0x7FFFFFFF;
    for (let k: i32 = gIdx - 1; k >= 0; k--) {
      if (k == gIdx - 1 && lz > 0) {
        remSticky |= load<u32>(bufPtr + <usize>(k << 2)) & ((1 << (32 - lz)) - 1);
      } else {
        remSticky |= load<u32>(bufPtr + <usize>(k << 2));
      }
    }
  }

  // Round-to-nearest-even (RN)
  const lsb = load<u32>(p + 16) & 1;
  if (guardBit != 0 && (remSticky != 0 || lsb != 0)) {
    let carry: u64 = 1;
    for (let i: i32 = 0; i < 8; i++) {
      const s = <u64>load<u32>(p + 16 + <usize>(i << 2)) + carry;
      store<u32>(p + 16 + <usize>(i << 2), <u32>s);
      carry = s >> 32;
      if (carry == 0) break;
    }
    if (carry != 0) {
      // Carry overflowed out of 256 bits -> 0.5 * 2^(finalExp + 1)
      for (let i: i32 = 0; i < 7; i++) {
        const lo = load<u32>(p + 16 + <usize>(i << 2));
        const hi = load<u32>(p + 16 + <usize>((i + 1) << 2));
        store<u32>(p + 16 + <usize>(i << 2), (lo >> 1) | (hi << 31));
      }
      store<u32>(p + 16 + 28, 0x80000000);
      store<i32>(p + 8, finalExp + 1);
    }
    store<u32>(p + 12, 1);
  }
}

export function mpfrCmpAbs(a: i32, b: i32): i32 {
  const fa = getFlags(a);
  const fb = getFlags(b);
  if (fa == FLAG_ZERO && fb == FLAG_ZERO) return 0;
  if (fa == FLAG_ZERO) return -1;
  if (fb == FLAG_ZERO) return 1;
  const ea = getExp(a);
  const eb = getExp(b);
  if (ea != eb) return ea < eb ? -1 : 1;
  for (let i: i32 = 7; i >= 0; i--) {
    const la = getLimb(a, i);
    const lb = getLimb(b, i);
    if (la != lb) return la < lb ? -1 : 1;
  }
  return 0;
}

export function mpfrCmp(a: i32, b: i32): i32 {
  const fa = getFlags(a);
  const fb = getFlags(b);
  if (fa == FLAG_ZERO && fb == FLAG_ZERO) return 0;
  const sa = getSign(a);
  const sb = getSign(b);
  if (sa != sb) return sa != 0 ? -1 : 1;
  const mag = mpfrCmpAbs(a, b);
  return sa != 0 ? -mag : mag;
}

// Shift an 8-limb significand right by `shiftBits` into a 16-limb buffer (limbs 0..15, placed at top 8..15)
function placeAndShiftRight16(srcSlot: i32, bufPtr: usize, shiftBits: i32): u32 {
  memory.fill(bufPtr, 0, 17 * 4);
  if (shiftBits >= 512) {
    return simdLimbsIsZero(slotPtr(srcSlot) + 16) ? 0 : 1;
  }
  const wShift = shiftBits >> 5;
  const bShift = shiftBits & 31;
  let sticky: u32 = 0;

  for (let i: i32 = 0; i < 8; i++) {
    const w = getLimb(srcSlot, i);
    const target = 8 + i - wShift;
    if (bShift == 0) {
      if (target >= 0) {
        store<u32>(bufPtr + <usize>(target << 2), w);
      } else {
        sticky |= w;
      }
    } else {
      const hiPart = w >> <u32>bShift;
      const loPart = w << <u32>(32 - bShift);
      if (target >= 0) {
        const cur = load<u32>(bufPtr + <usize>(target << 2));
        store<u32>(bufPtr + <usize>(target << 2), cur | hiPart);
      } else {
        sticky |= hiPart;
      }
      if (target - 1 >= 0) {
        const cur = load<u32>(bufPtr + <usize>((target - 1) << 2));
        store<u32>(bufPtr + <usize>((target - 1) << 2), cur | loPart);
      } else {
        sticky |= loPart;
      }
    }
  }
  return sticky;
}

export function mpfrAdd(dst: i32, a: i32, b: i32): void {
  const fa = getFlags(a);
  const fb = getFlags(b);
  if (fa == FLAG_ZERO) {
    mpfrCopy(dst, b);
    return;
  }
  if (fb == FLAG_ZERO) {
    mpfrCopy(dst, a);
    return;
  }
  const sa = getSign(a);
  const sb = getSign(b);

  // Order operands so |hi| >= |lo|
  let hi = a;
  let lo = b;
  if (mpfrCmpAbs(a, b) < 0) {
    hi = b;
    lo = a;
  }
  const resSign = getSign(hi);
  const expHi = getExp(hi);
  const expDiff = expHi - getExp(lo);

  // Place hi at limbs 8..15 of SCRATCH_A (buffer of 17 limbs; limb 16 catches carry)
  placeAndShiftRight16(hi, SCRATCH_A_PTR, 0);
  const sticky = placeAndShiftRight16(lo, SCRATCH_B_PTR, expDiff);

  if (sa == sb) {
    // Magnitude add: SCRATCH_A += SCRATCH_B
    let carry: u64 = 0;
    for (let i: i32 = 0; i < 16; i++) {
      const av = <u64>load<u32>(SCRATCH_A_PTR + <usize>(i << 2));
      const bv = <u64>load<u32>(SCRATCH_B_PTR + <usize>(i << 2));
      const s = av + bv + carry;
      store<u32>(SCRATCH_A_PTR + <usize>(i << 2), <u32>s);
      carry = s >> 32;
    }
    store<u32>(SCRATCH_A_PTR + (16 << 2), <u32>carry);
    // Value is SCRATCH_A * 2^(expHi - 16*32) -> limb 15 bit 31 corresponds to expHi
    // Using 17 limbs, limb 16 bit 31 corresponds to expHi + 32!
    normalizeAndRound(dst, resSign, expHi + 32, SCRATCH_A_PTR, 17, sticky);
  } else {
    // Magnitude subtract: SCRATCH_A -= SCRATCH_B (with sticky borrow if sticky != 0)
    let borrow: i64 = sticky != 0 ? 1 : 0;
    for (let i: i32 = 0; i < 16; i++) {
      const av = <i64>load<u32>(SCRATCH_A_PTR + <usize>(i << 2));
      const bv = <i64>load<u32>(SCRATCH_B_PTR + <usize>(i << 2));
      const d = av - bv - borrow;
      store<u32>(SCRATCH_A_PTR + <usize>(i << 2), <u32>d);
      borrow = d < 0 ? 1 : 0;
    }
    normalizeAndRound(dst, resSign, expHi, SCRATCH_A_PTR, 16, sticky);
  }
}

export function mpfrSub(dst: i32, a: i32, b: i32): void {
  if (getFlags(b) == FLAG_ZERO) {
    mpfrCopy(dst, a);
    return;
  }
  const tmpSlot: i32 = 126;
  mpfrCopy(tmpSlot, b);
  setSign(tmpSlot, getSign(tmpSlot) ^ 1);
  mpfrAdd(dst, a, tmpSlot);
}

export function mpfrMul(dst: i32, a: i32, b: i32): void {
  const fa = getFlags(a);
  const fb = getFlags(b);
  const sign = getSign(a) ^ getSign(b);
  if (fa == FLAG_ZERO || fb == FLAG_ZERO) {
    mpfrSetZero(dst, sign);
    return;
  }
  memory.fill(SCRATCH_PROD_PTR, 0, 17 * 4);
  for (let i: i32 = 0; i < MPFR_LIMBS; i++) {
    const ai = <u64>getLimb(a, i);
    let carry: u64 = 0;
    for (let j: i32 = 0; j < MPFR_LIMBS; j++) {
      const off = <usize>((i + j) << 2);
      const cur = <u64>load<u32>(SCRATCH_PROD_PTR + off);
      const p = ai * <u64>getLimb(b, j) + cur + carry;
      store<u32>(SCRATCH_PROD_PTR + off, <u32>p);
      carry = p >> 32;
    }
    store<u32>(SCRATCH_PROD_PTR + <usize>((i + MPFR_LIMBS) << 2), <u32>carry);
  }
  // Product of two [0.5, 1) significands lies in [0.25, 1), MSB at limb 15 bit 31 or 30
  const expSum = getExp(a) + getExp(b);
  normalizeAndRound(dst, sign, expSum, SCRATCH_PROD_PTR, 16, 0);
}

/**
 * 256-bit restoring binary division: dst = a / b.
 */
export function mpfrDiv(dst: i32, a: i32, b: i32): void {
  const fa = getFlags(a);
  const fb = getFlags(b);
  const sign = getSign(a) ^ getSign(b);
  if (fa == FLAG_ZERO) {
    mpfrSetZero(dst, sign);
    return;
  }
  if (fb == FLAG_ZERO) {
    mpfrSetZero(dst, sign);
    setFlags(dst, FLAG_INF);
    return;
  }

  // Load 9-limb remainder R (limbs 0..7 = a, limb 8 = 0) and 8-limb divisor D = b
  memory.fill(SCRATCH_REM_PTR, 0, 10 * 4);
  memory.fill(SCRATCH_B_PTR, 0, 10 * 4);
  memory.fill(SCRATCH_QUOT_PTR, 0, 10 * 4);
  for (let i: i32 = 0; i < 8; i++) {
    store<u32>(SCRATCH_REM_PTR + <usize>(i << 2), getLimb(a, i));
    store<u32>(SCRATCH_B_PTR + <usize>(i << 2), getLimb(b, i));
  }

  let expDiff = getExp(a) - getExp(b);
  // Compare 8-limb mantissas: if A >= B, quotient >= 1.0 so shift R right or bump expDiff + 1
  // Actually let's generate 260 quotient bits: first bit is 1 or 0; MSB will be at bit 259 or 258
  // Using 9 limbs (288 bits) in SCRATCH_QUOT_PTR
  const TOTAL_QBITS: i32 = 264;
  for (let bit: i32 = 0; bit < TOTAL_QBITS; bit++) {
    // Check if R >= B (9 limbs vs 8 limbs)
    let ge: bool = load<u32>(SCRATCH_REM_PTR + (8 << 2)) != 0;
    if (!ge) {
      ge = true;
      for (let i: i32 = 7; i >= 0; i--) {
        const rv = load<u32>(SCRATCH_REM_PTR + <usize>(i << 2));
        const bv = load<u32>(SCRATCH_B_PTR + <usize>(i << 2));
        if (rv != bv) {
          ge = rv > bv;
          break;
        }
      }
    }
    if (ge) {
      // R -= B
      let borrow: i64 = 0;
      for (let i: i32 = 0; i < 9; i++) {
        const rv = <i64>load<u32>(SCRATCH_REM_PTR + <usize>(i << 2));
        const bv = i < 8 ? <i64>load<u32>(SCRATCH_B_PTR + <usize>(i << 2)) : 0;
        const d = rv - bv - borrow;
        store<u32>(SCRATCH_REM_PTR + <usize>(i << 2), <u32>d);
        borrow = d < 0 ? 1 : 0;
      }
      // Set bit (TOTAL_QBITS - 1 - bit) in SCRATCH_QUOT_PTR
      const qbit = TOTAL_QBITS - 1 - bit;
      const qw = qbit >> 5;
      const qb = qbit & 31;
      const cur = load<u32>(SCRATCH_QUOT_PTR + <usize>(qw << 2));
      store<u32>(SCRATCH_QUOT_PTR + <usize>(qw << 2), cur | (1 << qb));
    }
    // Shift R left by 1 bit (9 limbs)
    let carry: u32 = 0;
    for (let i: i32 = 0; i < 9; i++) {
      const rv = load<u32>(SCRATCH_REM_PTR + <usize>(i << 2));
      store<u32>(SCRATCH_REM_PTR + <usize>(i << 2), (rv << 1) | carry);
      carry = rv >> 31;
    }
  }

  let remSticky: u32 = 0;
  for (let i: i32 = 0; i < 9; i++) {
    remSticky |= load<u32>(SCRATCH_REM_PTR + <usize>(i << 2));
  }
  // bit 263 corresponds to 2^0 * 2^expDiff, so limb 8 bit 31 (bit 287) corresponds to expDiff + 25
  normalizeAndRound(dst, sign, expDiff + 25, SCRATCH_QUOT_PTR, 9, remSticky);
}
