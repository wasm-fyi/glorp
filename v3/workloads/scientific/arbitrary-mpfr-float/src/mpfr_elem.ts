// 256-bit MPFR Newton reciprocal sqrt, AGM (pi, ln), exp, and CORDIC sin/cos.
import {
  CORDIC_ATAN_PTR,
  CORDIC_STATE_PTR,
  CORDIC_TMP_PTR,
  FLAG_ZERO,
  REG_BASE_TEMP,
  slotPtr,
} from "./arena";
import {
  getExp,
  getFlags,
  getLimb,
  getSign,
  mpfrAdd,
  mpfrCmpAbs,
  mpfrCopy,
  mpfrDiv,
  mpfrFromF64,
  mpfrFromI64,
  mpfrMul,
  mpfrSetZero,
  mpfrSub,
  mpfrToF64,
  setExp,
} from "./mpfr_arith";
import { mpfrCordicRotateTail } from "./simd_limbs";

export function mpfrMulPow2(dst: i32, src: i32, k: i32): void {
  mpfrCopy(dst, src);
  if (getFlags(dst) == 0) {
    setExp(dst, getExp(dst) + k);
  }
}

/**
 * 256-bit Newton-Raphson reciprocal square root: dst = 1 / sqrt(x)
 * y_{k+1} = 0.5 * y_k * (3 - x * y_k^2)
 */
export function mpfrInvSqrt(dst: i32, x: i32): void {
  const xf = mpfrToF64(x);
  const y0 = 1.0 / Math.sqrt(xf);

  const y = REG_BASE_TEMP + 0;
  const three = REG_BASE_TEMP + 1;
  const t1 = REG_BASE_TEMP + 2;
  const t2 = REG_BASE_TEMP + 3;
  const t3 = REG_BASE_TEMP + 4;

  mpfrFromF64(y, y0);
  mpfrFromI64(three, 3);

  // 4 Newton steps: 53 -> 106 -> 212 -> 256 -> 256 (verified converged)
  for (let iter: i32 = 0; iter < 4; iter++) {
    mpfrMul(t1, y, y);       // y^2
    mpfrMul(t2, x, t1);      // x * y^2
    mpfrSub(t3, three, t2);  // 3 - x * y^2
    mpfrMul(t1, y, t3);      // y * (3 - x * y^2)
    mpfrMulPow2(y, t1, -1);  // * 0.5
  }
  mpfrCopy(dst, y);
}

export function mpfrSqrt(dst: i32, x: i32): void {
  if (getFlags(x) == FLAG_ZERO) {
    mpfrSetZero(dst, 0);
    return;
  }
  const inv = REG_BASE_TEMP + 5;
  mpfrInvSqrt(inv, x);
  mpfrMul(dst, x, inv);
}

/**
 * Gauss-Legendre / Brent-Salamin AGM computation of pi to 256 bits.
 */
export function mpfrComputePi(dst: i32): void {
  const a = REG_BASE_TEMP + 6;
  const b = REG_BASE_TEMP + 7;
  const t = REG_BASE_TEMP + 8;
  const p = REG_BASE_TEMP + 9;
  const an = REG_BASE_TEMP + 10;
  const bn = REG_BASE_TEMP + 11;
  const diff = REG_BASE_TEMP + 12;
  const tmp = REG_BASE_TEMP + 13;
  const one = REG_BASE_TEMP + 14;
  const two = REG_BASE_TEMP + 15;

  mpfrFromI64(one, 1);
  mpfrFromI64(two, 2);
  mpfrCopy(a, one);
  mpfrInvSqrt(b, two);       // b0 = 1 / sqrt(2)
  mpfrMulPow2(t, one, -2);   // t0 = 1/4
  mpfrCopy(p, one);          // p0 = 1

  // 4 iterations reach > 320 bits for pi
  for (let k: i32 = 0; k < 5; k++) {
    mpfrAdd(tmp, a, b);
    mpfrMulPow2(an, tmp, -1);    // a_{k+1} = (a + b) / 2
    mpfrMul(tmp, a, b);
    mpfrSqrt(bn, tmp);           // b_{k+1} = sqrt(a * b)
    mpfrSub(diff, a, an);
    mpfrMul(tmp, diff, diff);
    mpfrMul(diff, p, tmp);
    mpfrSub(t, t, diff);         // t_{k+1} = t - p * (a - a_{k+1})^2
    mpfrMulPow2(p, p, 1);        // p_{k+1} = 2 * p
    mpfrCopy(a, an);
    mpfrCopy(b, bn);
  }

  mpfrAdd(tmp, a, b);
  mpfrMul(an, tmp, tmp);         // (a + b)^2
  mpfrMulPow2(bn, t, 2);         // 4 * t
  mpfrDiv(dst, an, bn);
}

/**
 * Computes Arithmetic-Geometric Mean AGM(a0, b0) to 256 bits.
 */
export function mpfrAgm(dst: i32, a0: i32, b0: i32): void {
  const a = REG_BASE_TEMP + 16;
  const b = REG_BASE_TEMP + 17;
  const an = REG_BASE_TEMP + 18;
  const bn = REG_BASE_TEMP + 19;
  const tmp = REG_BASE_TEMP + 20;

  mpfrCopy(a, a0);
  mpfrCopy(b, b0);

  for (let i: i32 = 0; i < 12; i++) {
    mpfrAdd(tmp, a, b);
    mpfrMulPow2(an, tmp, -1);
    mpfrMul(tmp, a, b);
    mpfrSqrt(bn, tmp);
    mpfrSub(tmp, an, bn);
    if (getFlags(tmp) == FLAG_ZERO || getExp(tmp) < getExp(an) - 252) {
      mpfrCopy(a, an);
      break;
    }
    mpfrCopy(a, an);
    mpfrCopy(b, bn);
  }
  mpfrCopy(dst, a);
}

/**
 * Computes ln(x) to 256 bits for x > 0 via argument halving (sqrt) + 2 * atanh((x-1)/(x+1)).
 */
export function mpfrLn(dst: i32, x: i32): void {
  const cur = REG_BASE_TEMP + 21;
  const one = REG_BASE_TEMP + 22;
  const u = REG_BASE_TEMP + 23;
  const u2 = REG_BASE_TEMP + 24;
  const num = REG_BASE_TEMP + 25;
  const den = REG_BASE_TEMP + 26;
  const term = REG_BASE_TEMP + 27;
  const sum = REG_BASE_TEMP + 28;
  const kReg = REG_BASE_TEMP + 29;
  const tmp = REG_BASE_TEMP + 30;

  mpfrFromI64(one, 1);
  mpfrCopy(cur, x);

  // Pull out power of 2 near 1, then take 6 square roots so |cur - 1| < 0.02
  const expShift = getExp(cur);
  setExp(cur, 0); // cur in [0.5, 1.0)
  for (let s: i32 = 0; s < 6; s++) {
    mpfrSqrt(cur, cur);
  }

  // u = (cur - 1) / (cur + 1)
  mpfrSub(num, cur, one);
  mpfrAdd(den, cur, one);
  mpfrDiv(u, num, den);
  mpfrMul(u2, u, u);

  // atanh(u) = sum_{k=0..25} u^(2k+1) / (2k+1)
  mpfrCopy(num, u);
  mpfrCopy(sum, u);
  for (let k: i32 = 1; k <= 26; k++) {
    mpfrMul(num, num, u2);
    mpfrFromI64(kReg, <i64>(2 * k + 1));
    mpfrDiv(term, num, kReg);
    mpfrAdd(sum, sum, term);
  }
  // Undo 6 sqrt steps (* 2^6) and * 2 for 2*atanh
  mpfrMulPow2(sum, sum, 7);

  if (expShift != 0) {
    // Compute ln(2) via atanh(1/3) = 2 * sum (1/3)^(2k+1) / (2k+1)
    const ln2 = REG_BASE_TEMP + 31;
    const t3 = REG_BASE_TEMP + 32;
    const inv9 = REG_BASE_TEMP + 33;
    const pw = REG_BASE_TEMP + 34;
    mpfrFromI64(t3, 3);
    mpfrDiv(pw, one, t3);       // 1/3
    mpfrMul(inv9, pw, pw);      // 1/9
    mpfrCopy(ln2, pw);
    for (let k: i32 = 1; k <= 85; k++) {
      mpfrMul(pw, pw, inv9);
      mpfrFromI64(kReg, <i64>(2 * k + 1));
      mpfrDiv(term, pw, kReg);
      mpfrAdd(ln2, ln2, term);
    }
    mpfrMulPow2(ln2, ln2, 1); // ln(2) = 2 * atanh(1/3)

    mpfrFromI64(tmp, <i64>expShift);
    mpfrMul(term, tmp, ln2);
    mpfrAdd(dst, sum, term);
  } else {
    mpfrCopy(dst, sum);
  }
}

/**
 * Computes exp(x) to 256 bits using argument reduction x = m * 2^-6 + ... -> Taylor on |r| < 0.02.
 */
export function mpfrExp(dst: i32, x: i32): void {
  const r = REG_BASE_TEMP + 35;
  const term = REG_BASE_TEMP + 36;
  const sum = REG_BASE_TEMP + 37;
  const kReg = REG_BASE_TEMP + 38;
  const one = REG_BASE_TEMP + 39;

  mpfrFromI64(one, 1);
  // Scale x down by 2^8 = 256 so Taylor series converges in ~42 terms to 256 bits
  const SCALE_POW: i32 = 8;
  mpfrMulPow2(r, x, -SCALE_POW);

  mpfrCopy(sum, one);
  mpfrCopy(term, one);
  for (let k: i32 = 1; k <= 46; k++) {
    mpfrMul(term, term, r);
    mpfrFromI64(kReg, <i64>k);
    mpfrDiv(term, term, kReg);
    mpfrAdd(sum, sum, term);
  }

  // Square 8 times to undo 2^-8 scaling
  for (let s: i32 = 0; s < SCALE_POW; s++) {
    mpfrMul(sum, sum, sum);
  }
  mpfrCopy(dst, sum);
}

// Convert a 256-bit MPFR float (magnitude < 2.0) into 2.254 fixed-point 8x u32 limbs at outPtr
function mpfrToFixed254(src: i32, outPtr: usize): void {
  memory.fill(outPtr, 0, 32);
  if (getFlags(src) == FLAG_ZERO) return;
  const exp = getExp(src); // value = 0.m * 2^exp; fixed 1.0 is bit 254 (limb 7 bit 30)
  // Top bit of MPFR is at bit 255; in 2.254 fixed point, bit 255 corresponds to 2^1
  // So shift right by (1 - exp) bits
  const shift = 1 - exp;
  if (shift >= 0 && shift < 256) {
    const wShift = shift >> 5;
    const bShift = shift & 31;
    for (let i: i32 = 0; i < 8; i++) {
      const w = getLimb(src, i);
      const dstIdx = i - wShift;
      if (dstIdx >= 0) {
        const cur = load<u32>(outPtr + <usize>(dstIdx << 2));
        store<u32>(outPtr + <usize>(dstIdx << 2), cur | (w >> <u32>bShift));
      }
      if (bShift > 0 && dstIdx - 1 >= 0) {
        const cur = load<u32>(outPtr + <usize>((dstIdx - 1) << 2));
        store<u32>(outPtr + <usize>((dstIdx - 1) << 2), cur | (w << <u32>(32 - bShift)));
      }
    }
  }
  if (getSign(src) != 0) {
    // Two's complement negate
    let carry: u64 = 1;
    for (let i: i32 = 0; i < 8; i++) {
      const v = <u64>(~load<u32>(outPtr + <usize>(i << 2))) + carry;
      store<u32>(outPtr + <usize>(i << 2), <u32>v);
      carry = v >> 32;
    }
  }
}

function fixed254ToMpfr(dst: i32, ptr: usize): void {
  let sign: i32 = 0;
  let tmpPtr = CORDIC_TMP_PTR;
  memory.copy(tmpPtr, ptr, 32);
  if (load<i32>(tmpPtr + 28) < 0) {
    sign = 1;
    let carry: u64 = 1;
    for (let i: i32 = 0; i < 8; i++) {
      const v = <u64>(~load<u32>(tmpPtr + <usize>(i << 2))) + carry;
      store<u32>(tmpPtr + <usize>(i << 2), <u32>v);
      carry = v >> 32;
    }
  }
  // Find MSB in tmpPtr (8 limbs)
  let top: i32 = -1;
  for (let i: i32 = 7; i >= 0; i--) {
    if (load<u32>(tmpPtr + <usize>(i << 2)) != 0) {
      top = i;
      break;
    }
  }
  if (top < 0) {
    mpfrSetZero(dst, 0);
    return;
  }
  const topW = load<u32>(tmpPtr + <usize>(top << 2));
  const lz = <i32>clz<u32>(topW);
  const bitPos = top * 32 + (31 - lz);
  // bit 254 = 1.0 (exp = 1); bitPos -> exp = bitPos - 254 + 1
  const exp = bitPos - 253;
  const shift = (7 - top) * 32 + lz;
  const p = slotPtr(dst);
  memory.fill(p, 0, 48);
  store<i32>(p, sign);
  store<i32>(p + 4, 0);
  store<i32>(p + 8, exp);

  const wShift = shift >> 5;
  const bShift = shift & 31;
  for (let i: i32 = 7; i >= 0; i--) {
    const srcIdx = i - wShift;
    let w: u32 = 0;
    if (srcIdx >= 0) w = load<u32>(tmpPtr + <usize>(srcIdx << 2)) << <u32>bShift;
    if (bShift > 0 && srcIdx - 1 >= 0) {
      w |= load<u32>(tmpPtr + <usize>((srcIdx - 1) << 2)) >> <u32>(32 - bShift);
    }
    store<u32>(p + 16 + <usize>(i << 2), w);
  }
}

/**
 * Populates 256-bit atan(2^-k) table for k = 0..63 and returns CORDIC gain K_n.
 */
export function mpfrInitCordicTable(gainDst: i32, piSlot: i32): void {
  const one = REG_BASE_TEMP + 40;
  const x = REG_BASE_TEMP + 41;
  const x2 = REG_BASE_TEMP + 42;
  const pw = REG_BASE_TEMP + 43;
  const term = REG_BASE_TEMP + 44;
  const sum = REG_BASE_TEMP + 45;
  const kReg = REG_BASE_TEMP + 46;
  const gain = REG_BASE_TEMP + 47;

  mpfrFromI64(one, 1);
  mpfrCopy(gain, one);

  for (let k: i32 = 0; k < 64; k++) {
    // atan(2^-k)
    if (k == 0) {
      // atan(1) = pi / 4
      mpfrMulPow2(sum, piSlot, -2);
    } else {
      mpfrMulPow2(x, one, -k); // 2^-k
      mpfrMul(x2, x, x);
      mpfrCopy(pw, x);
      mpfrCopy(sum, x);
      const maxTerms = k == 1 ? 130 : (260 / (2 * k)) + 3;
      for (let t: i32 = 1; t <= maxTerms; t++) {
        mpfrMul(pw, pw, x2);
        mpfrFromI64(kReg, <i64>(2 * t + 1));
        mpfrDiv(term, pw, kReg);
        if ((t & 1) != 0) {
          mpfrSub(sum, sum, term);
        } else {
          mpfrAdd(sum, sum, term);
        }
        if (getExp(term) < -262) break;
      }
    }
    mpfrToFixed254(sum, CORDIC_ATAN_PTR + <usize>(k * 32));

    // Update CORDIC scale factor K *= 1 / sqrt(1 + 2^(-2k))
    if (k < 64) {
      mpfrMulPow2(x2, one, -(2 * k));
      mpfrAdd(term, one, x2);
      mpfrInvSqrt(pw, term);
      mpfrMul(gain, gain, pw);
    }
  }
  mpfrCopy(gainDst, gain);
}

/**
 * Computes (sin(theta), cos(theta)) using 256-bit CORDIC tail-recursive WAT engine.
 * Assumes |theta| <= pi/2.
 */
export function mpfrCordicSinCos(sinDst: i32, cosDst: i32, theta: i32, gainSlot: i32): void {
  mpfrToFixed254(gainSlot, CORDIC_STATE_PTR + 0);   // X0 = K_n
  memory.fill(CORDIC_STATE_PTR + 32, 0, 32);        // Y0 = 0
  mpfrToFixed254(theta, CORDIC_STATE_PTR + 64);     // Z0 = theta

  // Execute 64 iterations of 256-bit shift-add CORDIC via tail-call WAT engine
  mpfrCordicRotateTail(CORDIC_STATE_PTR, CORDIC_ATAN_PTR, CORDIC_TMP_PTR, 64);

  fixed254ToMpfr(cosDst, CORDIC_STATE_PTR + 0);
  fixed254ToMpfr(sinDst, CORDIC_STATE_PTR + 32);
}
