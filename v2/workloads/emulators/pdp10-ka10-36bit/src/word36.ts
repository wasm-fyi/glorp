// 36-bit two's complement word and halfword primitives for DEC PDP-10 KA10.
// Words are stored in the lower 36 bits of a 64-bit unsigned integer.

export const MASK36: u64 = 0xFFFFFFFFF;
export const SIGN36: u64 = 0x800000000;
export const MASK18: u64 = 0x3FFFF;
export const SIGN18: u64 = 0x20000;

@inline
export function mask36(x: u64): u64 {
  return x & MASK36;
}

@inline
export function sext36(x: u64): i64 {
  const v = x & MASK36;
  return (v & SIGN36) != 0 ? <i64>(v | 0xFFFFFFF000000000) : <i64>v;
}

@inline
export function sext18(x: u64): u64 {
  const h = x & MASK18;
  return (h & SIGN18) != 0 ? (h | 0x3FFFF0000) : h;
}

@inline
export function leftHalf(w: u64): u64 {
  return (w >> 18) & MASK18;
}

@inline
export function rightHalf(w: u64): u64 {
  return w & MASK18;
}

@inline
export function packHalves(lh: u64, rh: u64): u64 {
  return ((lh & MASK18) << 18) | (rh & MASK18);
}

// PDP-10 flag bits in left half of PC word (bits 0..17 in DEC numbering -> bits 35..18 in u64)
export const FLAG_AROV: u32 = 1 << 17; // Bit 0: Arithmetic overflow
export const FLAG_CRY0: u32 = 1 << 16; // Bit 1: Carry out of bit 0 (MSB)
export const FLAG_CRY1: u32 = 1 << 15; // Bit 2: Carry out of bit 1 (sign bit boundary)
export const FLAG_FOV: u32  = 1 << 14; // Bit 3: Floating overflow
export const FLAG_BIS: u32  = 1 << 13; // Bit 4: Byte increment suppression (First Part Done)
export const FLAG_USER: u32 = 1 << 12; // Bit 5: User mode
export const FLAG_TRAP1: u32 = 1 << 9; // Bit 8: Trap 1
export const FLAG_TRAP2: u32 = 1 << 8; // Bit 9: Trap 2

export class Alu36Result {
  val: u64 = 0;
  flagsSet: u32 = 0;
}

export const gAluRes = new Alu36Result();

export function add36(a: u64, b: u64): void {
  const ua = a & MASK36;
  const ub = b & MASK36;
  const sum = ua + ub;
  const cry0: u64 = (sum >> 36) & 1;
  const low35 = (ua & 0x7FFFFFFFF) + (ub & 0x7FFFFFFFF);
  const cry1: u64 = (low35 >> 35) & 1;
  let f: u32 = 0;
  if (cry0 != 0) f |= FLAG_CRY0;
  if (cry1 != 0) f |= FLAG_CRY1;
  if (cry0 != cry1) f |= FLAG_AROV | FLAG_TRAP1;
  gAluRes.val = sum & MASK36;
  gAluRes.flagsSet = f;
}

export function sub36(a: u64, b: u64): void {
  // PDP-10 subtraction is A + (~B + 1)
  const nb = ((~b) & MASK36) + 1;
  add36(a, nb & MASK36);
  // Note: ~0 + 1 wraps to 0x1000000000 which sets CRY0 & CRY1 when b == 0
  if ((b & MASK36) == 0) {
    gAluRes.flagsSet |= FLAG_CRY0 | FLAG_CRY1;
  }
}

export function neg36(a: u64): void {
  const ua = a & MASK36;
  if (ua == 0) {
    gAluRes.val = 0;
    gAluRes.flagsSet = FLAG_CRY0 | FLAG_CRY1;
  } else if (ua == SIGN36) {
    // -(-2^35) overflows
    gAluRes.val = SIGN36;
    gAluRes.flagsSet = FLAG_AROV | FLAG_CRY1 | FLAG_TRAP1;
  } else {
    gAluRes.val = ((~ua) + 1) & MASK36;
    gAluRes.flagsSet = 0;
  }
}

// Signed 36x36 -> 72-bit product: hi36 (bits 70..35? On PDP-10 MUL, sign bit duplicated or 70-bit + sign)
// Specifically on KA10: product of two 36-bit signed ints is a 71-bit signed number stored across AC (sign + high 35 bits) and AC+1 (sign + low 35 bits).
export class Mul72Result {
  hi: u64 = 0;
  lo: u64 = 0;
  overflow: bool = false;
}

export const gMulRes = new Mul72Result();

export function mul36(a: u64, b: u64): void {
  const sa = sext36(a);
  const sb = sext36(b);
  // Special case: (-2^35) * (-2^35) = +2^70 overflows 70-bit magnitude
  if ((a & MASK36) == SIGN36 && (b & MASK36) == SIGN36) {
    gMulRes.hi = SIGN36;
    gMulRes.lo = 0;
    gMulRes.overflow = true;
    return;
  }
  const neg = (sa < 0) != (sb < 0);
  const ua: u64 = sa < 0 ? <u64>(-sa) : <u64>sa;
  const ub: u64 = sb < 0 ? <u64>(-sb) : <u64>sb;

  // Split 36-bit unsigned values into 18-bit halves for exact 72-bit multiply
  const aLo = ua & MASK18;
  const aHi = ua >> 18;
  const bLo = ub & MASK18;
  const bHi = ub >> 18;

  const p0 = aLo * bLo;
  const p1 = aLo * bHi + aHi * bLo;
  const p2 = aHi * bHi;

  const lo36_full = p0 + ((p1 & MASK18) << 18);
  const carry = lo36_full >> 36;
  const lo36 = lo36_full & MASK36;
  const hi36 = (p2 + (p1 >> 18) + carry) & MASK36;

  // Convert 72-bit unsigned (hi36, lo36) to PDP-10 doubleword (sign in bit 35 of both words, 35 bits magnitude each)
  let magHi = (hi36 << 1) | (lo36 >> 35);
  let magLo = lo36 & 0x7FFFFFFFF;
  if (neg && (magHi != 0 || magLo != 0)) {
    // 70-bit two's complement
    magLo = ((~magLo) + 1) & 0x7FFFFFFFF;
    const borrow: u64 = magLo == 0 ? 1 : 0;
    magHi = ((~magHi) + borrow) & 0x7FFFFFFFF;
    gMulRes.hi = magHi | SIGN36;
    gMulRes.lo = magLo | SIGN36;
  } else {
    gMulRes.hi = magHi & 0x7FFFFFFFF;
    gMulRes.lo = magLo & 0x7FFFFFFFF;
  }
  gMulRes.overflow = false;
}

export function imul36(a: u64, b: u64): void {
  const sa = sext36(a);
  const sb = sext36(b);
  const prod = sa * sb;
  // Check if fits in signed 36-bit range [-2^35, 2^35 - 1]
  // Note: i64 mul wraps mod 2^64, so check via 72-bit product
  mul36(a, b);
  const hiS = gMulRes.hi;
  const loWord = (<u64>prod) & MASK36;
  const signBit = (loWord & SIGN36) != 0;
  const expectedHi: u64 = signBit ? MASK36 : 0;
  gAluRes.val = loWord;
  gAluRes.flagsSet = (gMulRes.overflow || hiS != expectedHi) ? (FLAG_AROV | FLAG_TRAP1) : 0;
}

export function idiv36(a: u64, b: u64): bool {
  const sb = sext36(b);
  if (sb == 0) {
    return false;
  }
  const sa = sext36(a);
  if ((a & MASK36) == SIGN36 && sb == -1) {
    return false;
  }
  const q = sa / sb;
  const r = sa % sb;
  gMulRes.hi = (<u64>q) & MASK36;
  gMulRes.lo = (<u64>r) & MASK36;
  return true;
}

// Arithmetic shift on 36-bit signed word (shift count E signed 18-bit)
export function ash36(w: u64, shiftRaw: i32): u64 {
  const sw = sext36(w);
  if (shiftRaw == 0) return w & MASK36;
  if (shiftRaw > 0) {
    const sh = shiftRaw >= 36 ? 35 : shiftRaw;
    // Preserve sign bit (bit 35), shift bits 34..0 left
    const shifted = (<u64>(sw << sh)) & 0x7FFFFFFFF;
    return (w & SIGN36) | shifted;
  } else {
    const sh = -shiftRaw;
    if (sh >= 35) return sw < 0 ? MASK36 : 0;
    return (<u64>(sw >> sh)) & MASK36;
  }
}

export function lsh36(w: u64, shiftRaw: i32): u64 {
  const uw = w & MASK36;
  if (shiftRaw == 0) return uw;
  if (shiftRaw > 0) {
    if (shiftRaw >= 36) return 0;
    return (uw << shiftRaw) & MASK36;
  } else {
    const sh = -shiftRaw;
    if (sh >= 36) return 0;
    return uw >> sh;
  }
}

export function rot36(w: u64, shiftRaw: i32): u64 {
  const uw = w & MASK36;
  let sh = shiftRaw % 36;
  if (sh < 0) sh += 36;
  if (sh == 0) return uw;
  return ((uw << sh) | (uw >> (36 - sh))) & MASK36;
}

// JFFO: Find First One (count leading zeros in 36-bit word)
export function jffo36(w: u64): i32 {
  const uw = w & MASK36;
  if (uw == 0) return 0;
  // clz(u64) counts leading zeros in 64 bits; bits 63..36 are 28 zeros
  return <i32>clz(uw) - 28;
}
