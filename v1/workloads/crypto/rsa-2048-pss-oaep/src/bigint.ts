// Constant-time 64-limb (2048-bit) and 32-limb (1024-bit) Montgomery bigint engine
// with 4-bit fixed-window constant-time CRT exponentiation.

import {
  KEY_DP,
  KEY_DQ,
  KEY_N,
  KEY_N_R2,
  KEY_P,
  KEY_P_R1,
  KEY_P_R2,
  KEY_Q,
  KEY_QINV_MONT,
  KEY_Q_R1,
  KEY_Q_R2,
  LIMBS_N,
  LIMBS_P,
  N_N0INV,
  P_N0INV,
  Q_N0INV,
} from "./keys";

// Static scratch buffers (zero dynamic allocation, 100% idempotent)
const MONT_T: usize = memory.data((LIMBS_N + 2) * 4);
const MONT_DIFF: usize = memory.data(LIMBS_N * 4);
const ONE_64: usize = memory.data(LIMBS_N * 4);

const PUB_XM: usize = memory.data(LIMBS_N * 4);
const PUB_ACC: usize = memory.data(LIMBS_N * 4);
const PUB_TMP: usize = memory.data(LIMBS_N * 4);

// 16-entry constant-time fixed-window table for 32-limb (1024-bit) modular exponentiation
const WIN_TBL: usize = memory.data(16 * LIMBS_P * 4);
const WIN_SEL: usize = memory.data(LIMBS_P * 4);
const WIN_ACC: usize = memory.data(LIMBS_P * 4);
const WIN_TMP: usize = memory.data(LIMBS_P * 4);

// CRT scratch buffers
const CRT_LO: usize = memory.data(LIMBS_P * 4);
const CRT_HI: usize = memory.data(LIMBS_P * 4);
const CRT_LO_M: usize = memory.data(LIMBS_P * 4);
const CRT_HI_T: usize = memory.data(LIMBS_P * 4);
const CRT_HI_M: usize = memory.data(LIMBS_P * 4);
const CRT_BASE: usize = memory.data(LIMBS_P * 4);
const CRT_MP: usize = memory.data(LIMBS_P * 4);
const CRT_MQ: usize = memory.data(LIMBS_P * 4);
const CRT_DIFF: usize = memory.data(LIMBS_P * 4);
const CRT_H: usize = memory.data(LIMBS_P * 4);

@inline
function getLimb(ptr: usize, idx: i32): u32 {
  return load<u32>(ptr + <usize>(idx << 2));
}

@inline
function setLimb(ptr: usize, idx: i32, val: u32): void {
  store<u32>(ptr + <usize>(idx << 2), val);
}

@inline
function ctEq32(a: u32, b: u32): u32 {
  const x = a ^ b;
  const q = (x | (0 - x)) >>> 31;
  return q - 1; // 0xFFFFFFFF if a == b, else 0
}

function copyLimbs(dst: usize, src: usize, n: i32): void {
  for (let i: i32 = 0; i < n; i++) {
    setLimb(dst, i, getLimb(src, i));
  }
}

function zeroLimbs(dst: usize, n: i32): void {
  for (let i: i32 = 0; i < n; i++) {
    setLimb(dst, i, 0);
  }
}

// Constant-time select: dst[i] = mask ? a[i] : b[i] (mask is 0 or 0xFFFFFFFF)
function ctSelectLimbs(dst: usize, a: usize, b: usize, mask: u32, n: i32): void {
  const nmask = ~mask;
  for (let i: i32 = 0; i < n; i++) {
    setLimb(dst, i, (getLimb(a, i) & mask) | (getLimb(b, i) & nmask));
  }
}

// Constant-time comparison: returns 1 if a < b, 0 otherwise
export function bigintLt(a: usize, b: usize, n: i32): u32 {
  let borrow: u64 = 0;
  for (let i: i32 = 0; i < n; i++) {
    const v: u64 = <u64>getLimb(a, i) - <u64>getLimb(b, i) - borrow;
    borrow = (v >>> 63) & 1;
  }
  return <u32>borrow;
}

// Constant-time conditional subtraction: dst = (a >= mod) ? (a - mod) : a
function ctSubIfGe(dst: usize, a: usize, mod: usize, n: i32): void {
  let borrow: u64 = 0;
  for (let i: i32 = 0; i < n; i++) {
    const v: u64 = <u64>getLimb(a, i) - <u64>getLimb(mod, i) - borrow;
    setLimb(MONT_DIFF, i, <u32>v);
    borrow = (v >>> 63) & 1;
  }
  const mask: u32 = <u32>(0 - (1 - borrow));
  ctSelectLimbs(dst, MONT_DIFF, a, mask, n);
}

// Constant-time modular addition: dst = (a + b) mod mod (assumes a, b < mod)
function modAdd(dst: usize, a: usize, b: usize, mod: usize, n: i32): void {
  let carry: u64 = 0;
  for (let i: i32 = 0; i < n; i++) {
    const v: u64 = <u64>getLimb(a, i) + <u64>getLimb(b, i) + carry;
    setLimb(MONT_T, i, <u32>v);
    carry = v >>> 32;
  }
  let borrow: u64 = 0;
  for (let i: i32 = 0; i < n; i++) {
    const v: u64 = <u64>getLimb(MONT_T, i) - <u64>getLimb(mod, i) - borrow;
    setLimb(MONT_DIFF, i, <u32>v);
    borrow = (v >>> 63) & 1;
  }
  const useReduced: u32 = <u32>(0 - ((carry | (1 - borrow)) & 1));
  ctSelectLimbs(dst, MONT_DIFF, MONT_T, useReduced, n);
}

// Constant-time modular subtraction: dst = (a - b) mod mod (assumes a, b < mod)
function modSub(dst: usize, a: usize, b: usize, mod: usize, n: i32): void {
  let borrow: u64 = 0;
  for (let i: i32 = 0; i < n; i++) {
    const v: u64 = <u64>getLimb(a, i) - <u64>getLimb(b, i) - borrow;
    setLimb(MONT_DIFF, i, <u32>v);
    borrow = (v >>> 63) & 1;
  }
  let carry: u64 = 0;
  for (let i: i32 = 0; i < n; i++) {
    const v: u64 = <u64>getLimb(MONT_DIFF, i) + <u64>getLimb(mod, i) + carry;
    setLimb(MONT_T, i, <u32>v);
    carry = v >>> 32;
  }
  const mask: u32 = <u32>(0 - borrow);
  ctSelectLimbs(dst, MONT_T, MONT_DIFF, mask, n);
}

// Constant-time CIOS Montgomery multiplication: dst = a * b * R^(-1) mod mod
// Works for both n = 32 (1024-bit CRT factors) and n = 64 (2048-bit modulus).
export function montMul(dst: usize, a: usize, b: usize, mod: usize, n0inv: u32, n: i32): void {
  zeroLimbs(MONT_T, n + 2);

  for (let i: i32 = 0; i < n; i++) {
    const bi: u64 = <u64>getLimb(b, i);
    let carry: u64 = 0;
    for (let j: i32 = 0; j < n; j++) {
      const prod: u64 = <u64>getLimb(MONT_T, j) + <u64>getLimb(a, j) * bi + carry;
      setLimb(MONT_T, j, <u32>prod);
      carry = prod >>> 32;
    }
    let sum: u64 = <u64>getLimb(MONT_T, n) + carry;
    setLimb(MONT_T, n, <u32>sum);
    setLimb(MONT_T, n + 1, <u32>(sum >>> 32));

    // Montgomery reduction step
    const m: u64 = <u64>(getLimb(MONT_T, 0) * n0inv);
    const prod0: u64 = <u64>getLimb(MONT_T, 0) + m * <u64>getLimb(mod, 0);
    carry = prod0 >>> 32;
    for (let j: i32 = 1; j < n; j++) {
      const prod: u64 = <u64>getLimb(MONT_T, j) + m * <u64>getLimb(mod, j) + carry;
      setLimb(MONT_T, j - 1, <u32>prod);
      carry = prod >>> 32;
    }
    sum = <u64>getLimb(MONT_T, n) + carry;
    setLimb(MONT_T, n - 1, <u32>sum);
    setLimb(MONT_T, n, getLimb(MONT_T, n + 1) + <u32>(sum >>> 32));
    setLimb(MONT_T, n + 1, 0);
  }

  let borrow: u64 = 0;
  for (let i: i32 = 0; i < n; i++) {
    const v: u64 = <u64>getLimb(MONT_T, i) - <u64>getLimb(mod, i) - borrow;
    setLimb(MONT_DIFF, i, <u32>v);
    borrow = (v >>> 63) & 1;
  }
  const useReduced: u32 = <u32>(0 - ((<u64>getLimb(MONT_T, n) | (1 - borrow)) & 1));
  ctSelectLimbs(dst, MONT_DIFF, MONT_T, useReduced, n);
}

// Convert 256-byte big-endian octet string (OS2IP) into 64-limb little-endian bigint.
export function os2ip64(bytesPtr: usize, dstLimbs: usize): void {
  for (let i: i32 = 0; i < LIMBS_N; i++) {
    const off = <usize>((LIMBS_N - 1 - i) << 2);
    const w: u32 =
      (<u32>load<u8>(bytesPtr + off + 0) << 24) |
      (<u32>load<u8>(bytesPtr + off + 1) << 16) |
      (<u32>load<u8>(bytesPtr + off + 2) << 8) |
      <u32>load<u8>(bytesPtr + off + 3);
    setLimb(dstLimbs, i, w);
  }
}

// Convert 64-limb little-endian bigint into 256-byte big-endian octet string (I2OSP).
export function i2osp64(srcLimbs: usize, outBytesPtr: usize): void {
  for (let i: i32 = 0; i < LIMBS_N; i++) {
    const off = <usize>((LIMBS_N - 1 - i) << 2);
    const w = getLimb(srcLimbs, i);
    store<u8>(outBytesPtr + off + 0, <u8>((w >>> 24) & 0xff));
    store<u8>(outBytesPtr + off + 1, <u8>((w >>> 16) & 0xff));
    store<u8>(outBytesPtr + off + 2, <u8>((w >>> 8) & 0xff));
    store<u8>(outBytesPtr + off + 3, <u8>(w & 0xff));
  }
}

// Public RSA-2048 exponentiation: out = x^65537 mod N (64-limb Montgomery)
export function rsaPublicExp64(out: usize, x: usize): void {
  zeroLimbs(ONE_64, LIMBS_N);
  setLimb(ONE_64, 0, 1);

  // Convert into Montgomery domain: xm = x * R mod N
  montMul(PUB_XM, x, KEY_N_R2, KEY_N, N_N0INV, LIMBS_N);
  copyLimbs(PUB_ACC, PUB_XM, LIMBS_N);

  // 65537 = 2^16 + 1: 16 squarings + 1 multiplication
  for (let s: i32 = 0; s < 16; s++) {
    montMul(PUB_TMP, PUB_ACC, PUB_ACC, KEY_N, N_N0INV, LIMBS_N);
    copyLimbs(PUB_ACC, PUB_TMP, LIMBS_N);
  }
  montMul(PUB_TMP, PUB_ACC, PUB_XM, KEY_N, N_N0INV, LIMBS_N);

  // Convert back out of Montgomery domain
  montMul(out, PUB_TMP, ONE_64, KEY_N, N_N0INV, LIMBS_N);
}

// Constant-time 4-bit fixed-window Montgomery exponentiation for 32-limb (1024-bit) CRT prime.
// baseMont is already in Montgomery form mod `mod`; writes normal-form result to `out`.
function montPow32CT(
  out: usize,
  baseMont: usize,
  exp: usize,
  mod: usize,
  r1: usize,
  n0inv: u32
): void {
  const stride: usize = <usize>(LIMBS_P * 4);
  // Precompute table[k] = base^k * R mod `mod` for k = 0..15
  copyLimbs(WIN_TBL, r1, LIMBS_P);
  copyLimbs(WIN_TBL + stride, baseMont, LIMBS_P);
  for (let k: i32 = 2; k < 16; k++) {
    montMul(
      WIN_TBL + <usize>k * stride,
      WIN_TBL + <usize>(k - 1) * stride,
      baseMont,
      mod,
      n0inv,
      LIMBS_P
    );
  }

  copyLimbs(WIN_ACC, r1, LIMBS_P);

  for (let limb: i32 = LIMBS_P - 1; limb >= 0; limb--) {
    const w = getLimb(exp, limb);
    for (let shift: i32 = 28; shift >= 0; shift -= 4) {
      // 4 squarings per 4-bit window
      montMul(WIN_TMP, WIN_ACC, WIN_ACC, mod, n0inv, LIMBS_P);
      montMul(WIN_ACC, WIN_TMP, WIN_TMP, mod, n0inv, LIMBS_P);
      montMul(WIN_TMP, WIN_ACC, WIN_ACC, mod, n0inv, LIMBS_P);
      montMul(WIN_ACC, WIN_TMP, WIN_TMP, mod, n0inv, LIMBS_P);

      const nib: u32 = (w >>> (<u32>shift)) & 0xf;
      // Constant-time full table scan across all 16 entries
      copyLimbs(WIN_SEL, WIN_TBL, LIMBS_P);
      for (let k: i32 = 1; k < 16; k++) {
        const mask = ctEq32(nib, <u32>k);
        ctSelectLimbs(WIN_SEL, WIN_TBL + <usize>k * stride, WIN_SEL, mask, LIMBS_P);
      }
      montMul(WIN_TMP, WIN_ACC, WIN_SEL, mod, n0inv, LIMBS_P);
      copyLimbs(WIN_ACC, WIN_TMP, LIMBS_P);
    }
  }

  // Convert out of Montgomery domain: multiply by 1
  zeroLimbs(ONE_64, LIMBS_P);
  setLimb(ONE_64, 0, 1);
  montMul(out, WIN_ACC, ONE_64, mod, n0inv, LIMBS_P);
}

// Constant-time reduction of 64-limb c (c_lo + c_hi * 2^1024) into Montgomery form mod 32-limb prime:
// cMont = (c_lo + c_hi * R32) * R32 mod m
function reduce64ToMont32(dstMont: usize, c64: usize, mod: usize, r2: usize, n0inv: u32): void {
  ctSubIfGe(CRT_LO, c64, mod, LIMBS_P);
  ctSubIfGe(CRT_HI, c64 + <usize>(LIMBS_P * 4), mod, LIMBS_P);

  montMul(CRT_LO_M, CRT_LO, r2, mod, n0inv, LIMBS_P);
  montMul(CRT_HI_T, CRT_HI, r2, mod, n0inv, LIMBS_P);
  montMul(CRT_HI_M, CRT_HI_T, r2, mod, n0inv, LIMBS_P);
  modAdd(dstMont, CRT_LO_M, CRT_HI_M, mod, LIMBS_P);
}

// Exact 32-limb * 32-limb -> 64-limb multiplication, then add 32-limb `addend` into result.
function mulAdd32x32(out64: usize, a32: usize, b32: usize, addend32: usize): void {
  zeroLimbs(out64, LIMBS_N);
  for (let i: i32 = 0; i < LIMBS_P; i++) {
    const ai: u64 = <u64>getLimb(a32, i);
    let carry: u64 = 0;
    for (let j: i32 = 0; j < LIMBS_P; j++) {
      const p: u64 = <u64>getLimb(out64, i + j) + ai * <u64>getLimb(b32, j) + carry;
      setLimb(out64, i + j, <u32>p);
      carry = p >>> 32;
    }
    setLimb(out64, i + LIMBS_P, <u32>carry);
  }

  let carry: u64 = 0;
  for (let i: i32 = 0; i < LIMBS_P; i++) {
    const s: u64 = <u64>getLimb(out64, i) + <u64>getLimb(addend32, i) + carry;
    setLimb(out64, i, <u32>s);
    carry = s >>> 32;
  }
  for (let i: i32 = LIMBS_P; i < LIMBS_N; i++) {
    const s: u64 = <u64>getLimb(out64, i) + carry;
    setLimb(out64, i, <u32>s);
    carry = s >>> 32;
  }
}

// Constant-time RSA-2048 private CRT exponentiation:
//   mp = (c mod p)^dp mod p
//   mq = (c mod q)^dq mod q
//   h  = (mp - mq) * qinv mod p
//   m  = mq + h * q
export function rsaPrivateCRT(out64: usize, c64: usize): void {
  // Compute mp = c^dp mod p
  reduce64ToMont32(CRT_BASE, c64, KEY_P, KEY_P_R2, P_N0INV);
  montPow32CT(CRT_MP, CRT_BASE, KEY_DP, KEY_P, KEY_P_R1, P_N0INV);

  // Compute mq = c^dq mod q
  reduce64ToMont32(CRT_BASE, c64, KEY_Q, KEY_Q_R2, Q_N0INV);
  montPow32CT(CRT_MQ, CRT_BASE, KEY_DQ, KEY_Q, KEY_Q_R1, Q_N0INV);

  // Recombine via Garner's formula (p > q guarantees mq < p)
  modSub(CRT_DIFF, CRT_MP, CRT_MQ, KEY_P, LIMBS_P);
  montMul(CRT_H, CRT_DIFF, KEY_QINV_MONT, KEY_P, P_N0INV, LIMBS_P);
  mulAdd32x32(out64, CRT_H, KEY_Q, CRT_MQ);
}
