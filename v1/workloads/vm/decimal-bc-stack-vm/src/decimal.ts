// Arbitrary-precision base-100 BCD arithmetic engine with exact bc/dc scale tracking.
// Zero GC heap allocations: all BCD registers & temporaries live in static memory.data arenas.

export const MAX_LIMBS: i32 = 160; // Up to 320 decimal digits per register
export const WORK_LIMBS: i32 = 336;
// Slot layout (bytes): sign(4) + scale(4) + len(4) + limbs(160) = 172 bytes
export const SLOT_BYTES: i32 = 12 + MAX_LIMBS;
export const POOL_SLOTS: i32 = 528;

const g_pool: usize = memory.data(POOL_SLOTS * SLOT_BYTES);
const g_tmpA: usize = memory.data(WORK_LIMBS);
const g_tmpB: usize = memory.data(WORK_LIMBS);
const g_tmpP: usize = memory.data(WORK_LIMBS);
const g_tmpQ: usize = memory.data(WORK_LIMBS);
const g_tmpR: usize = memory.data(WORK_LIMBS);
const g_tmpX: usize = memory.data(WORK_LIMBS);
const g_tmpY: usize = memory.data(WORK_LIMBS);
const g_tmpN: usize = memory.data(WORK_LIMBS);
const g_tmpD: usize = memory.data(WORK_LIMBS);

@inline
function slotPtr(idx: i32): usize {
  return g_pool + <usize>(idx * SLOT_BYTES);
}

@inline
export function bcdGetSign(idx: i32): i32 {
  return load<i32>(slotPtr(idx), 0);
}

@inline
export function bcdSetSign(idx: i32, s: i32): void {
  store<i32>(slotPtr(idx), s, 0);
}

@inline
export function bcdGetScale(idx: i32): i32 {
  return load<i32>(slotPtr(idx), 4);
}

@inline
export function bcdSetScale(idx: i32, sc: i32): void {
  store<i32>(slotPtr(idx), sc, 4);
}

@inline
export function bcdGetLen(idx: i32): i32 {
  return load<i32>(slotPtr(idx), 8);
}

@inline
export function bcdSetLen(idx: i32, len: i32): void {
  store<i32>(slotPtr(idx), len, 8);
}

@inline
export function bcdGetLimb(idx: i32, k: i32): i32 {
  return <i32>load<u8>(slotPtr(idx) + 12 + <usize>k);
}

@inline
export function bcdSetLimb(idx: i32, k: i32, v: i32): void {
  store<u8>(slotPtr(idx) + 12 + <usize>k, <u8>v);
}

@inline
function fracLimbs(scale: i32): i32 {
  return (scale + 1) >> 1;
}

function zeroBuf(ptr: usize, n: i32): void {
  for (let i: i32 = 0; i < n; i++) {
    store<u8>(ptr + <usize>i, 0);
  }
}

function copyBuf(dst: usize, src: usize, n: i32): void {
  for (let i: i32 = 0; i < n; i++) {
    store<u8>(dst + <usize>i, load<u8>(src + <usize>i));
  }
}

export function bcdResetPool(): void {
  for (let i: i32 = 0; i < POOL_SLOTS; i++) {
    bcdZero(i, 0);
  }
}

export function bcdZero(idx: i32, scale: i32): void {
  bcdSetSign(idx, 1);
  bcdSetScale(idx, scale);
  bcdSetLen(idx, 0);
}

export function bcdCopy(dst: i32, src: i32): void {
  if (dst == src) return;
  const pDst = slotPtr(dst);
  const pSrc = slotPtr(src);
  const len = bcdGetLen(src);
  store<i32>(pDst, load<i32>(pSrc, 0), 0);
  store<i32>(pDst, load<i32>(pSrc, 4), 4);
  store<i32>(pDst, len, 8);
  for (let i: i32 = 0; i < len; i++) {
    store<u8>(pDst + 12 + <usize>i, load<u8>(pSrc + 12 + <usize>i));
  }
}

function trimLen(ptr: usize, len: i32): i32 {
  while (len > 0 && load<u8>(ptr + <usize>(len - 1)) == 0) {
    len--;
  }
  return len;
}

function bcdTrim(idx: i32): void {
  const p = slotPtr(idx) + 12;
  let len = bcdGetLen(idx);
  while (len > 0 && load<u8>(p + <usize>(len - 1)) == 0) {
    len--;
  }
  bcdSetLen(idx, len);
  if (len == 0) {
    bcdSetSign(idx, 1);
  }
}

export function bcdFromInt(idx: i32, val: i64, scale: i32 = 0): void {
  bcdZero(idx, scale);
  if (val == 0) return;
  let sign: i32 = 1;
  let u: u64;
  if (val < 0) {
    sign = -1;
    u = <u64>(-val);
  } else {
    u = <u64>val;
  }
  const fl = fracLimbs(scale);
  let pos: i32 = 0;
  for (let i: i32 = 0; i < fl; i++) {
    bcdSetLimb(idx, pos++, 0);
  }
  while (u > 0 && pos < MAX_LIMBS) {
    bcdSetLimb(idx, pos++, <i32>(u % 100));
    u /= 100;
  }
  bcdSetSign(idx, sign);
  bcdSetScale(idx, scale);
  bcdSetLen(idx, pos);
  bcdTrim(idx);
}

@inline
function asciiAt(s: string, i: i32): i32 {
  return <i32>load<u16>(changetype<usize>(s) + <usize>(i << 1));
}

// Parse ASCII decimal literal like "-123.4560" into BCD register with exact scale
export function bcdFromAscii(idx: i32, s: string): void {
  const n = s.length;
  let i: i32 = 0;
  let sign: i32 = 1;
  if (i < n && asciiAt(s, i) == 45) { // '-'
    sign = -1;
    i++;
  } else if (i < n && asciiAt(s, i) == 43) { // '+'
    i++;
  }

  let dotPos: i32 = -1;
  for (let j: i32 = i; j < n; j++) {
    if (asciiAt(s, j) == 46) { // '.'
      dotPos = j;
      break;
    }
  }

  const intStart = i;
  const intEnd = dotPos >= 0 ? dotPos : n;
  const fracStart = dotPos >= 0 ? dotPos + 1 : n;
  const fracEnd = n;
  const scale = fracEnd - fracStart;
  const fl = fracLimbs(scale);

  bcdZero(idx, scale);
  let pos: i32 = 0;

  // Fill fractional pairs from least-significant end to decimal point
  if (scale > 0) {
    if ((scale & 1) != 0) {
      const d = asciiAt(s, fracEnd - 1) - 48;
      bcdSetLimb(idx, pos++, d * 10);
      for (let j: i32 = fracEnd - 2; j >= fracStart; j -= 2) {
        const lo = asciiAt(s, j) - 48;
        const hi = asciiAt(s, j - 1) - 48;
        bcdSetLimb(idx, pos++, hi * 10 + lo);
      }
    } else {
      for (let j: i32 = fracEnd - 1; j >= fracStart; j -= 2) {
        const lo = asciiAt(s, j) - 48;
        const hi = asciiAt(s, j - 1) - 48;
        bcdSetLimb(idx, pos++, hi * 10 + lo);
      }
    }
  }

  // Fill integer pairs from decimal point leftward
  for (let j: i32 = intEnd - 1; j >= intStart; j -= 2) {
    const lo = asciiAt(s, j) - 48;
    const hi = (j - 1 >= intStart) ? (asciiAt(s, j - 1) - 48) : 0;
    if (pos < MAX_LIMBS) {
      bcdSetLimb(idx, pos++, hi * 10 + lo);
    }
  }
  while (pos < fl) {
    bcdSetLimb(idx, pos++, 0);
  }

  bcdSetSign(idx, sign);
  bcdSetScale(idx, scale);
  bcdSetLen(idx, pos);
  bcdTrim(idx);
}

export function bcdToInt(idx: i32): i64 {
  const len = bcdGetLen(idx);
  const fl = fracLimbs(bcdGetScale(idx));
  if (len <= fl) return 0;
  let val: i64 = 0;
  for (let i: i32 = len - 1; i >= fl; i--) {
    val = val * 100 + <i64>bcdGetLimb(idx, i);
  }
  return bcdGetSign(idx) < 0 ? -val : val;
}

// Compare raw unsigned limb buffers a[0..la-1] vs b[0..lb-1]
function cmpRaw(a: usize, la: i32, b: usize, lb: i32): i32 {
  const ta = trimLen(a, la);
  const tb = trimLen(b, lb);
  if (ta != tb) return ta < tb ? -1 : 1;
  for (let i: i32 = ta - 1; i >= 0; i--) {
    const va = <i32>load<u8>(a + <usize>i);
    const vb = <i32>load<u8>(b + <usize>i);
    if (va != vb) return va < vb ? -1 : 1;
  }
  return 0;
}

// out = a + b (unsigned raw limbs), returns length
function addRaw(out: usize, a: usize, la: i32, b: usize, lb: i32): i32 {
  const maxL = la > lb ? la : lb;
  let carry: i32 = 0;
  for (let i: i32 = 0; i < maxL; i++) {
    const va = i < la ? <i32>load<u8>(a + <usize>i) : 0;
    const vb = i < lb ? <i32>load<u8>(b + <usize>i) : 0;
    let s = va + vb + carry;
    if (s >= 100) {
      s -= 100;
      carry = 1;
    } else {
      carry = 0;
    }
    store<u8>(out + <usize>i, <u8>s);
  }
  let outL = maxL;
  if (carry > 0 && outL < WORK_LIMBS) {
    store<u8>(out + <usize>outL, <u8>carry);
    outL++;
  }
  return trimLen(out, outL);
}

// out = a - b (assumes a >= b unsigned raw limbs), returns length
function subRaw(out: usize, a: usize, la: i32, b: usize, lb: i32): i32 {
  let borrow: i32 = 0;
  for (let i: i32 = 0; i < la; i++) {
    const va = <i32>load<u8>(a + <usize>i);
    const vb = i < lb ? <i32>load<u8>(b + <usize>i) : 0;
    let d = va - vb - borrow;
    if (d < 0) {
      d += 100;
      borrow = 1;
    } else {
      borrow = 0;
    }
    store<u8>(out + <usize>i, <u8>d);
  }
  return trimLen(out, la);
}

// out = a * k (where 0 <= k <= 99), returns length
function mulSmallRaw(out: usize, a: usize, la: i32, k: i32): i32 {
  if (k == 0 || la == 0) return 0;
  let carry: i32 = 0;
  for (let i: i32 = 0; i < la; i++) {
    const p = <i32>load<u8>(a + <usize>i) * k + carry;
    store<u8>(out + <usize>i, <u8>(p % 100));
    carry = p / 100;
  }
  let outL = la;
  while (carry > 0 && outL < WORK_LIMBS) {
    store<u8>(out + <usize>outL, <u8>(carry % 100));
    carry /= 100;
    outL++;
  }
  return trimLen(out, outL);
}

// Shift left by shiftLimbs into dst buffer, returns new length
function loadShifted(dst: usize, idx: i32, shiftLimbs: i32, mul10: bool): i32 {
  const len = bcdGetLen(idx);
  if (len == 0) return 0;
  for (let i: i32 = 0; i < shiftLimbs; i++) {
    store<u8>(dst + <usize>i, 0);
  }
  const src = slotPtr(idx) + 12;
  if (!mul10) {
    for (let i: i32 = 0; i < len; i++) {
      if (shiftLimbs + i < WORK_LIMBS) {
        store<u8>(dst + <usize>(shiftLimbs + i), load<u8>(src + <usize>i));
      }
    }
    return trimLen(dst, min<i32>(shiftLimbs + len, WORK_LIMBS));
  } else {
    let carry: i32 = 0;
    let pos: i32 = shiftLimbs;
    for (let i: i32 = 0; i < len; i++) {
      const p = <i32>load<u8>(src + <usize>i) * 10 + carry;
      if (pos < WORK_LIMBS) {
        store<u8>(dst + <usize>pos, <u8>(p % 100));
      }
      pos++;
      carry = p / 100;
    }
    if (carry > 0 && pos < WORK_LIMBS) {
      store<u8>(dst + <usize>pos, <u8>carry);
      pos++;
    }
    return trimLen(dst, min<i32>(pos, WORK_LIMBS));
  }
}

export function bcdCmp(a: i32, b: i32): i32 {
  const la = bcdGetLen(a);
  const lb = bcdGetLen(b);
  if (la == 0 && lb == 0) return 0;
  const sa = la == 0 ? 1 : bcdGetSign(a);
  const sb = lb == 0 ? 1 : bcdGetSign(b);
  if (sa != sb) return sa < sb ? -1 : 1;

  const fa = fracLimbs(bcdGetScale(a));
  const fb = fracLimbs(bcdGetScale(b));
  const fmax = fa > fb ? fa : fb;
  const lenA = loadShifted(g_tmpA, a, fmax - fa, false);
  const lenB = loadShifted(g_tmpB, b, fmax - fb, false);
  const c = cmpRaw(g_tmpA, lenA, g_tmpB, lenB);
  return sa > 0 ? c : -c;
}

export function bcdAddSub(dst: i32, a: i32, b: i32, negateB: bool): void {
  const sa = bcdGetLen(a) == 0 ? 1 : bcdGetSign(a);
  let sb = bcdGetLen(b) == 0 ? 1 : bcdGetSign(b);
  if (negateB) sb = -sb;

  const scA = bcdGetScale(a);
  const scB = bcdGetScale(b);
  const outScale = scA > scB ? scA : scB;
  const fa = fracLimbs(scA);
  const fb = fracLimbs(scB);
  const fo = fracLimbs(outScale);

  const lenA = loadShifted(g_tmpA, a, fo - fa, false);
  const lenB = loadShifted(g_tmpB, b, fo - fb, false);

  let outLen: i32 = 0;
  let outSign: i32 = 1;
  if (sa == sb) {
    outLen = addRaw(g_tmpP, g_tmpA, lenA, g_tmpB, lenB);
    outSign = sa;
  } else {
    const c = cmpRaw(g_tmpA, lenA, g_tmpB, lenB);
    if (c == 0) {
      bcdZero(dst, outScale);
      return;
    } else if (c > 0) {
      outLen = subRaw(g_tmpP, g_tmpA, lenA, g_tmpB, lenB);
      outSign = sa;
    } else {
      outLen = subRaw(g_tmpP, g_tmpB, lenB, g_tmpA, lenA);
      outSign = sb;
    }
  }

  const copyLen = outLen < MAX_LIMBS ? outLen : MAX_LIMBS;
  bcdSetSign(dst, copyLen == 0 ? 1 : outSign);
  bcdSetScale(dst, outScale);
  bcdSetLen(dst, copyLen);
  copyBuf(slotPtr(dst) + 12, g_tmpP, copyLen);
  bcdTrim(dst);
}

export function bcdMul(dst: i32, a: i32, b: i32, scaleReg: i32): void {
  const scA = bcdGetScale(a);
  const scB = bcdGetScale(b);
  let maxSc = scaleReg > scA ? scaleReg : scA;
  if (scB > maxSc) maxSc = scB;
  let outScale = scA + scB;
  if (outScale > maxSc) outScale = maxSc;

  const la = bcdGetLen(a);
  const lb = bcdGetLen(b);
  if (la == 0 || lb == 0) {
    bcdZero(dst, outScale);
    return;
  }

  const outSign = bcdGetSign(a) * bcdGetSign(b);
  const fa = fracLimbs(scA);
  const fb = fracLimbs(scB);
  const totalFracLimbs = fa + fb;
  const outFracLimbs = fracLimbs(outScale);
  const drop = totalFracLimbs - outFracLimbs;

  const prodLen = la + lb;
  zeroBuf(g_tmpP, prodLen + 2);
  const pA = slotPtr(a) + 12;
  const pB = slotPtr(b) + 12;

  for (let i: i32 = 0; i < la; i++) {
    const va = <i32>load<u8>(pA + <usize>i);
    if (va == 0) continue;
    let carry: i32 = 0;
    for (let j: i32 = 0; j < lb; j++) {
      const idx = i + j;
      const cur = <i32>load<u8>(g_tmpP + <usize>idx) + va * <i32>load<u8>(pB + <usize>j) + carry;
      store<u8>(g_tmpP + <usize>idx, <u8>(cur % 100));
      carry = cur / 100;
    }
    let k = i + lb;
    while (carry > 0) {
      const cur = <i32>load<u8>(g_tmpP + <usize>k) + carry;
      store<u8>(g_tmpP + <usize>k, <u8>(cur % 100));
      carry = cur / 100;
      k++;
    }
  }

  const actualLen = trimLen(g_tmpP, prodLen);
  if (actualLen <= drop) {
    bcdZero(dst, outScale);
    return;
  }

  let copyLen = actualLen - drop;
  if (copyLen > MAX_LIMBS) copyLen = MAX_LIMBS;
  const pDst = slotPtr(dst) + 12;
  copyBuf(pDst, g_tmpP + <usize>drop, copyLen);

  if ((outScale & 1) != 0 && copyLen > 0) {
    const d0 = <i32>load<u8>(pDst);
    store<u8>(pDst, <u8>((d0 / 10) * 10));
  }

  bcdSetSign(dst, outSign);
  bcdSetScale(dst, outScale);
  bcdSetLen(dst, copyLen);
  bcdTrim(dst);
}

// Unsigned base-100 long division: q = floor(num / den), rem = num % den.
// Returns qLen. Uses g_tmpR as working remainder.
function divRaw(qOut: usize, num: usize, nLen: i32, den: usize, dLen: i32): i32 {
  const ln = trimLen(num, nLen);
  const ld = trimLen(den, dLen);
  if (ld == 0) return 0;
  if (ln < ld) return 0;

  zeroBuf(g_tmpR, ld + 2);
  let rLen: i32 = 0;
  const qMax = ln;
  zeroBuf(qOut, qMax);

  for (let i: i32 = ln - 1; i >= 0; i--) {
    // r = r * 100 + num[i]
    for (let j: i32 = rLen; j > 0; j--) {
      store<u8>(g_tmpR + <usize>j, load<u8>(g_tmpR + <usize>(j - 1)));
    }
    store<u8>(g_tmpR, load<u8>(num + <usize>i));
    rLen = trimLen(g_tmpR, rLen + 1);

    if (cmpRaw(g_tmpR, rLen, den, ld) < 0) {
      store<u8>(qOut + <usize>i, 0);
      continue;
    }

    // Binary search quotient limb q in 1..99
    let lo: i32 = 1;
    let hi: i32 = 99;
    let best: i32 = 0;
    while (lo <= hi) {
      const mid = (lo + hi) >> 1;
      const pLen = mulSmallRaw(g_tmpD, den, ld, mid);
      const c = cmpRaw(g_tmpD, pLen, g_tmpR, rLen);
      if (c <= 0) {
        best = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    store<u8>(qOut + <usize>i, <u8>best);
    if (best > 0) {
      const pLen = mulSmallRaw(g_tmpD, den, ld, best);
      rLen = subRaw(g_tmpR, g_tmpR, rLen, g_tmpD, pLen);
    }
  }
  return trimLen(qOut, qMax);
}

export function bcdDiv(dst: i32, a: i32, b: i32, scaleReg: i32): bool {
  const lb = bcdGetLen(b);
  if (lb == 0) return false;
  const outScale = scaleReg;
  const la = bcdGetLen(a);
  if (la == 0) {
    bcdZero(dst, outScale);
    return true;
  }

  const outSign = bcdGetSign(a) * bcdGetSign(b);
  const fa = fracLimbs(bcdGetScale(a));
  const fb = fracLimbs(bcdGetScale(b));
  const k = outScale >> 1;
  const odd = (outScale & 1) != 0;

  let lenA: i32;
  let lenB: i32;
  if (fb + k >= fa) {
    lenA = loadShifted(g_tmpA, a, fb + k - fa, odd);
    lenB = loadShifted(g_tmpB, b, 0, false);
  } else {
    lenA = loadShifted(g_tmpA, a, 0, odd);
    lenB = loadShifted(g_tmpB, b, fa - fb - k, false);
  }

  let qLen = divRaw(g_tmpQ, g_tmpA, lenA, g_tmpB, lenB);
  if (odd && qLen > 0) {
    qLen = mulSmallRaw(g_tmpP, g_tmpQ, qLen, 10);
    copyBuf(g_tmpQ, g_tmpP, qLen);
  }

  const copyLen = qLen < MAX_LIMBS ? qLen : MAX_LIMBS;
  bcdSetSign(dst, copyLen == 0 ? 1 : outSign);
  bcdSetScale(dst, outScale);
  bcdSetLen(dst, copyLen);
  copyBuf(slotPtr(dst) + 12, g_tmpQ, copyLen);
  bcdTrim(dst);
  return true;
}

export function bcdMod(dst: i32, a: i32, b: i32, scaleReg: i32): bool {
  // bc semantics: a % b = a - (a / b) * b using scaleReg for division
  if (bcdGetLen(b) == 0) return false;
  const tmpQ = POOL_SLOTS - 2;
  const tmpP = POOL_SLOTS - 1;
  if (!bcdDiv(tmpQ, a, b, scaleReg)) return false;
  let mulSc = scaleReg + bcdGetScale(b);
  if (bcdGetScale(a) > mulSc) mulSc = bcdGetScale(a);
  bcdMul(tmpP, tmpQ, b, mulSc);
  bcdAddSub(dst, a, tmpP, true);
  return true;
}

// Integer square root on unsigned base-100 buffer g_tmpN[0..lenN-1] -> g_tmpQ
function isqrtRaw(lenN: i32): i32 {
  if (lenN == 0) return 0;
  // Initial upper-bound guess: 100^ceil(lenN/2)
  const gLimbs = (lenN + 1) >> 1;
  zeroBuf(g_tmpX, gLimbs + 1);
  store<u8>(g_tmpX + <usize>gLimbs, 1);
  let xLen: i32 = gLimbs + 1;

  for (let iter: i32 = 0; iter < 40; iter++) {
    // q = N / x
    const qLen = divRaw(g_tmpQ, g_tmpN, lenN, g_tmpX, xLen);
    // sum = x + q
    const sLen = addRaw(g_tmpY, g_tmpX, xLen, g_tmpQ, qLen);
    // x_next = sum / 2 (base-100 divide by 2 top-down)
    let rem: i32 = 0;
    for (let i: i32 = sLen - 1; i >= 0; i--) {
      const cur = rem * 100 + <i32>load<u8>(g_tmpY + <usize>i);
      store<u8>(g_tmpY + <usize>i, <u8>(cur >> 1));
      rem = cur & 1;
    }
    const nextLen = trimLen(g_tmpY, sLen);
    if (cmpRaw(g_tmpY, nextLen, g_tmpX, xLen) >= 0) {
      copyBuf(g_tmpQ, g_tmpX, xLen);
      return xLen;
    }
    copyBuf(g_tmpX, g_tmpY, nextLen);
    xLen = nextLen;
  }
  copyBuf(g_tmpQ, g_tmpX, xLen);
  return xLen;
}

export function bcdSqrt(dst: i32, a: i32, scaleReg: i32): bool {
  const la = bcdGetLen(a);
  const scA = bcdGetScale(a);
  const outScale = scaleReg > scA ? scaleReg : scA;
  if (la == 0) {
    bcdZero(dst, outScale);
    return true;
  }
  if (bcdGetSign(a) < 0) return false;

  const fa = fracLimbs(scA);
  const shift = outScale - fa;
  const lenN = loadShifted(g_tmpN, a, shift, false);
  let rLen = isqrtRaw(lenN);

  if ((outScale & 1) != 0 && rLen > 0) {
    rLen = mulSmallRaw(g_tmpP, g_tmpQ, rLen, 10);
    copyBuf(g_tmpQ, g_tmpP, rLen);
  }

  const copyLen = rLen < MAX_LIMBS ? rLen : MAX_LIMBS;
  bcdSetSign(dst, 1);
  bcdSetScale(dst, outScale);
  bcdSetLen(dst, copyLen);
  copyBuf(slotPtr(dst) + 12, g_tmpQ, copyLen);
  bcdTrim(dst);
  return true;
}

export function bcdPow(dst: i32, base: i32, expInt: i64, scaleReg: i32): bool {
  if (expInt == 0) {
    bcdFromInt(dst, 1, 0);
    return true;
  }
  const neg = expInt < 0;
  let e: u64 = neg ? <u64>(-expInt) : <u64>expInt;

  const tmpBase = POOL_SLOTS - 3;
  const tmpAcc = POOL_SLOTS - 4;
  const tmpOne = POOL_SLOTS - 5;

  bcdCopy(tmpBase, base);
  bcdFromInt(tmpAcc, 1, 0);
  const workScale = neg ? (scaleReg + 6) : scaleReg;

  while (e > 0) {
    if ((e & 1) != 0) {
      bcdMul(tmpAcc, tmpAcc, tmpBase, workScale);
    }
    e >>= 1;
    if (e > 0) {
      bcdMul(tmpBase, tmpBase, tmpBase, workScale);
    }
  }

  if (neg) {
    bcdFromInt(tmpOne, 1, 0);
    return bcdDiv(dst, tmpOne, tmpAcc, scaleReg);
  }
  bcdCopy(dst, tmpAcc);
  return true;
}

export function bcdHash(h: u64, idx: i32): u64 {
  const sign = bcdGetLen(idx) == 0 ? 1 : bcdGetSign(idx);
  const scale = bcdGetScale(idx);
  const len = bcdGetLen(idx);

  h ^= <u64>(sign < 0 ? 1 : 0);
  h *= 0x100000001b3;
  h ^= <u64>scale;
  h *= 0x100000001b3;
  h ^= <u64>len;
  h *= 0x100000001b3;

  const p = slotPtr(idx) + 12;
  for (let i: i32 = 0; i < len; i++) {
    h ^= <u64>load<u8>(p + <usize>i);
    h *= 0x100000001b3;
  }
  return h;
}
