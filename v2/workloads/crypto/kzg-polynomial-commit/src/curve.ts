// BN254 G1 (Jacobian & Affine) and G2 (Affine) elliptic curve arithmetic + window Pippenger MSM.
import {
  FE_BYTES, FQ_ONE, FQ_TWO, FQ_THREE,
  feZero, feCopy, feLoadStatic, feIsZero, feEq,
  fqAdd, fqSub, fqNeg, fqMul, fqSqr, fqDouble, fqInv, frFromMont
} from "./field";
import {
  FQ2_BYTES, fq2Zero, fq2Copy, fq2IsZero, fq2Eq,
  fq2Add, fq2Sub, fq2Neg, fq2Double, fq2Mul, fq2Sqr, fq2Inv
} from "./tower";

export const G1_AFF_BYTES: usize = 64;   // (x, y) in Fq
export const G1_JAC_BYTES: usize = 96;   // (X, Y, Z) in Fq
export const G2_AFF_BYTES: usize = 128;  // (x, y) in Fq2

// G2 generator coordinates in Montgomery Fq2
const G2_X0: StaticArray<u64> = [0x8e83b5d102bc2026, 0xdceb1935497b0172, 0xfbb8264797811adf, 0x19573841af96503b];
const G2_X1: StaticArray<u64> = [0xafb4737da84c6140, 0x6043dd5a5802d8c4, 0x09e950fc52a02f86, 0x14fef0833aea7b6b];
const G2_Y0: StaticArray<u64> = [0x619dfa9d886be9f6, 0xfe7fd297f59e9b78, 0xff9e1a62231b7dfe, 0x28fd7eebae9e4206];
const G2_Y1: StaticArray<u64> = [0x64095b56c71856ee, 0xdc57f922327d3cbb, 0x55f935be33351076, 0x0da4a0e693fd6482];

// Scratch pools
const G1_T: usize = memory.data(512);
const G2_T: usize = memory.data(768);
const MSM_BUCKETS: usize = memory.data(16 * 96);
const MSM_RUN: usize = memory.data(96);
const MSM_SUM: usize = memory.data(96);
const MSM_ACC: usize = memory.data(96);
const SCALAR_NORM: usize = memory.data(32);

// Fixed-base 4-bit window table for G1 generator: 64 windows * 16 affine points * 64 bytes = 65536 bytes
const G1_GEN_TABLE: usize = memory.data(64 * 16 * 64);
let g1GenTableReady: bool = false;

// ---- G1 ----
export function g1GenAff(d: usize): void {
  feLoadStatic(d, FQ_ONE);
  feLoadStatic(d + 32, FQ_TWO);
}

@inline export function g1JacSetInf(p: usize): void {
  feLoadStatic(p, FQ_ONE);
  feLoadStatic(p + 32, FQ_ONE);
  feZero(p + 64);
}

@inline export function g1JacIsInf(p: usize): bool {
  return feIsZero(p + 64);
}

@inline export function g1JacCopy(d: usize, s: usize): void {
  memory.copy(d, s, G1_JAC_BYTES);
}

@inline export function g1AffCopy(d: usize, s: usize): void {
  memory.copy(d, s, G1_AFF_BYTES);
}

export function g1AffFromJac(d: usize, p: usize): void {
  if (g1JacIsInf(p)) {
    memory.fill(d, 0, G1_AFF_BYTES);
    return;
  }
  const zinv = G1_T;
  const zinv2 = G1_T + 32;
  const zinv3 = G1_T + 64;
  fqInv(zinv, p + 64);
  fqSqr(zinv2, zinv);
  fqMul(zinv3, zinv2, zinv);
  fqMul(d, p, zinv2);
  fqMul(d + 32, p + 32, zinv3);
}

export function g1AffNeg(d: usize, p: usize): void {
  feCopy(d, p);
  fqNeg(d + 32, p + 32);
}

export function g1AffOnCurve(p: usize): bool {
  const y2 = G1_T;
  const x3 = G1_T + 32;
  const b = G1_T + 64;
  fqSqr(y2, p + 32);
  fqSqr(x3, p);
  fqMul(x3, x3, p);
  feLoadStatic(b, FQ_THREE);
  fqAdd(x3, x3, b);
  return feEq(y2, x3);
}

export function g1JacDouble(d: usize, p: usize): void {
  if (g1JacIsInf(p) || feIsZero(p + 32)) {
    g1JacSetInf(d);
    return;
  }
  const a = G1_T;
  const b = G1_T + 32;
  const c = G1_T + 64;
  const dd = G1_T + 96;
  const e = G1_T + 128;
  const f = G1_T + 160;
  const t = G1_T + 192;

  fqSqr(a, p);
  fqSqr(b, p + 32);
  fqSqr(c, b);

  // D = 2 * ((X + B)^2 - A - C)
  fqAdd(t, p, b);
  fqSqr(t, t);
  fqSub(t, t, a);
  fqSub(t, t, c);
  fqDouble(dd, t);

  // E = 3 * A
  fqDouble(e, a);
  fqAdd(e, e, a);
  fqSqr(f, e);

  // X3 = F - 2*D
  fqDouble(t, dd);
  fqSub(d, f, t);

  // Z3 = 2 * Y * Z
  fqMul(t, p + 32, p + 64);
  fqDouble(d + 64, t);

  // Y3 = E * (D - X3) - 8 * C
  fqSub(t, dd, d);
  fqMul(t, e, t);
  fqDouble(c, c); fqDouble(c, c); fqDouble(c, c);
  fqSub(d + 32, t, c);
}

export function g1JacAdd(d: usize, p: usize, q: usize): void {
  if (g1JacIsInf(p)) { g1JacCopy(d, q); return; }
  if (g1JacIsInf(q)) { g1JacCopy(d, p); return; }

  const z1z1 = G1_T + 224;
  const z2z2 = G1_T + 256;
  const u1 = G1_T + 288;
  const u2 = G1_T + 320;
  const s1 = G1_T + 352;
  const s2 = G1_T + 384;
  const h = G1_T + 416;
  const i = G1_T + 448;
  const j = G1_T + 480;

  fqSqr(z1z1, p + 64);
  fqSqr(z2z2, q + 64);
  fqMul(u1, p, z2z2);
  fqMul(u2, q, z1z1);
  fqMul(s1, p + 32, q + 64);
  fqMul(s1, s1, z2z2);
  fqMul(s2, q + 32, p + 64);
  fqMul(s2, s2, z1z1);

  if (feEq(u1, u2)) {
    if (feEq(s1, s2)) {
      g1JacDouble(d, p);
    } else {
      g1JacSetInf(d);
    }
    return;
  }

  fqSub(h, u2, u1);
  fqDouble(i, h);
  fqSqr(i, i);
  fqMul(j, h, i);

  const rr = G1_T;
  const v = G1_T + 32;
  const t = G1_T + 64;
  fqSub(rr, s2, s1);
  fqDouble(rr, rr);
  fqMul(v, u1, i);

  // X3 = r^2 - J - 2*V
  fqSqr(t, rr);
  fqSub(t, t, j);
  fqSub(t, t, v);
  fqSub(d, t, v);

  // Y3 = r*(V - X3) - 2*S1*J
  fqSub(t, v, d);
  fqMul(t, rr, t);
  fqMul(s1, s1, j);
  fqDouble(s1, s1);
  fqSub(d + 32, t, s1);

  // Z3 = ((Z1 + Z2)^2 - Z1Z1 - Z2Z2) * H
  fqAdd(t, p + 64, q + 64);
  fqSqr(t, t);
  fqSub(t, t, z1z1);
  fqSub(t, t, z2z2);
  fqMul(d + 64, t, h);
}

export function g1JacAddMixed(d: usize, p: usize, qAff: usize): void {
  if (g1JacIsInf(p)) {
    feCopy(d, qAff);
    feCopy(d + 32, qAff + 32);
    feLoadStatic(d + 64, FQ_ONE);
    return;
  }
  if (feIsZero(qAff) && feIsZero(qAff + 32)) {
    g1JacCopy(d, p);
    return;
  }

  const z1z1 = G1_T + 224;
  const u2 = G1_T + 256;
  const s2 = G1_T + 288;
  const h = G1_T + 320;
  const hh = G1_T + 352;
  const i = G1_T + 384;
  const j = G1_T + 416;
  const rr = G1_T + 448;
  const v = G1_T + 480;

  fqSqr(z1z1, p + 64);
  fqMul(u2, qAff, z1z1);
  fqMul(s2, qAff + 32, p + 64);
  fqMul(s2, s2, z1z1);

  if (feEq(p, u2)) {
    if (feEq(p + 32, s2)) {
      g1JacDouble(d, p);
    } else {
      g1JacSetInf(d);
    }
    return;
  }

  fqSub(h, u2, p);
  fqSqr(hh, h);
  fqDouble(i, hh); fqDouble(i, i);
  fqMul(j, h, i);
  fqSub(rr, s2, p + 32);
  fqDouble(rr, rr);
  fqMul(v, p, i);

  const t = G1_T;
  const t2 = G1_T + 32;
  fqSqr(t, rr);
  fqSub(t, t, j);
  fqSub(t, t, v);
  fqSub(d, t, v);

  fqSub(t, v, d);
  fqMul(t, rr, t);
  fqMul(t2, p + 32, j);
  fqDouble(t2, t2);
  fqSub(d + 32, t, t2);

  fqAdd(t, p + 64, h);
  fqSqr(t, t);
  fqSub(t, t, z1z1);
  fqSub(d + 64, t, hh);
}

// Precompute 64x16 affine fixed-base table for G1 generator
export function g1InitGenTable(): void {
  if (g1GenTableReady) return;
  const base = G1_T + 96;
  const acc = MSM_ACC;
  g1GenAff(base);
  feCopy(acc, base);
  feCopy(acc + 32, base + 32);
  feLoadStatic(acc + 64, FQ_ONE);

  for (let w: usize = 0; w < 64; w++) {
    const winOff = G1_GEN_TABLE + w * 16 * 64;
    memory.fill(winOff, 0, 64); // entry 0 = zero
    // entry 1 = acc
    g1AffFromJac(winOff + 64, acc);
    const cur = MSM_RUN;
    g1JacCopy(cur, acc);
    for (let k: usize = 2; k < 16; k++) {
      g1JacAdd(cur, cur, acc);
      g1AffFromJac(winOff + k * 64, cur);
    }
    // acc *= 16 (4 doublings) for next window
    if (w < 63) {
      g1JacDouble(acc, acc);
      g1JacDouble(acc, acc);
      g1JacDouble(acc, acc);
      g1JacDouble(acc, acc);
    }
  }
  g1GenTableReady = true;
}

// Fast fixed-base scalar multiplication [s]G1 where s is in Montgomery Fr
export function g1MulGenMont(dAff: usize, sMont: usize): void {
  g1InitGenTable();
  frFromMont(SCALAR_NORM, sMont);
  g1JacSetInf(MSM_ACC);
  for (let limb: usize = 0; limb < 4; limb++) {
    let w = load<u64>(SCALAR_NORM + (limb << 3));
    for (let nib: usize = 0; nib < 16; nib++) {
      const idx = <usize>(w & 0xf);
      if (idx != 0) {
        const winIdx = limb * 16 + nib;
        const pt = G1_GEN_TABLE + (winIdx * 16 + idx) * 64;
        g1JacAddMixed(MSM_ACC, MSM_ACC, pt);
      }
      w >>= 4;
    }
  }
  g1AffFromJac(dAff, MSM_ACC);
}

// General variable-base G1 scalar mul [s]P where s is in Montgomery Fr
export function g1MulAffMont(dAff: usize, pAff: usize, sMont: usize): void {
  frFromMont(SCALAR_NORM, sMont);
  g1JacSetInf(MSM_ACC);
  for (let limb: i32 = 3; limb >= 0; limb--) {
    const w = load<u64>(SCALAR_NORM + (<usize>limb << 3));
    for (let bit: i32 = 63; bit >= 0; bit--) {
      g1JacDouble(MSM_ACC, MSM_ACC);
      if (((w >> <u64>bit) & 1) != 0) {
        g1JacAddMixed(MSM_ACC, MSM_ACC, pAff);
      }
    }
  }
  g1AffFromJac(dAff, MSM_ACC);
}

// Window-by-window 4-bit Pippenger MSM over `count` affine G1 points and Montgomery Fr scalars
export function g1MsmMont(
  dAff: usize,
  pointsAff: usize,
  scalarsMont: usize,
  count: usize
): void {
  g1JacSetInf(MSM_ACC);

  // Convert scalars? Better: extract 4-bit nibble directly after converting one scalar at a time?
  // 4-bit windowing needs normal scalars; convert in place to scratch scalar buffer (256 * 32 = 8192 bytes)
  const normBuf = memory.data(256 * 32);
  for (let i: usize = 0; i < count; i++) {
    frFromMont(normBuf + i * 32, scalarsMont + i * 32);
  }

  for (let win: i32 = 63; win >= 0; win--) {
    if (!g1JacIsInf(MSM_ACC)) {
      g1JacDouble(MSM_ACC, MSM_ACC);
      g1JacDouble(MSM_ACC, MSM_ACC);
      g1JacDouble(MSM_ACC, MSM_ACC);
      g1JacDouble(MSM_ACC, MSM_ACC);
    }

    for (let b: usize = 1; b < 16; b++) {
      g1JacSetInf(MSM_BUCKETS + b * 96);
    }

    const limbIdx: usize = <usize>(win >> 4) << 3;
    const shift: u64 = <u64>((win & 15) << 2);
    for (let i: usize = 0; i < count; i++) {
      const digit: usize = <usize>((load<u64>(normBuf + i * 32 + limbIdx) >> shift) & 0xf);
      if (digit != 0) {
        const bPtr = MSM_BUCKETS + digit * 96;
        g1JacAddMixed(bPtr, bPtr, pointsAff + i * 64);
      }
    }

    g1JacSetInf(MSM_RUN);
    g1JacSetInf(MSM_SUM);
    for (let b: usize = 15; b >= 1; b--) {
      g1JacAdd(MSM_RUN, MSM_RUN, MSM_BUCKETS + b * 96);
      g1JacAdd(MSM_SUM, MSM_SUM, MSM_RUN);
    }
    g1JacAdd(MSM_ACC, MSM_ACC, MSM_SUM);
  }

  g1AffFromJac(dAff, MSM_ACC);
}

// ---- G2 ----
export function g2GenAff(d: usize): void {
  feLoadStatic(d, G2_X0);
  feLoadStatic(d + 32, G2_X1);
  feLoadStatic(d + 64, G2_Y0);
  feLoadStatic(d + 96, G2_Y1);
}

@inline export function g2AffCopy(d: usize, s: usize): void {
  memory.copy(d, s, G2_AFF_BYTES);
}

@inline export function g2AffIsInf(p: usize): bool {
  return fq2IsZero(p) && fq2IsZero(p + 64);
}

export function g2AffNeg(d: usize, p: usize): void {
  fq2Copy(d, p);
  fq2Neg(d + 64, p + 64);
}

export function g2AffAdd(d: usize, p: usize, q: usize): void {
  if (g2AffIsInf(p)) { g2AffCopy(d, q); return; }
  if (g2AffIsInf(q)) { g2AffCopy(d, p); return; }

  const lam = G2_T;
  const num = G2_T + 64;
  const den = G2_T + 128;
  const rx = G2_T + 192;
  const ry = G2_T + 256;

  if (fq2Eq(p, q)) {
    if (!fq2Eq(p + 64, q + 64) || fq2IsZero(p + 64)) {
      memory.fill(d, 0, G2_AFF_BYTES);
      return;
    }
    // lam = 3*x^2 / (2*y)
    fq2Sqr(num, p);
    fq2Double(den, num);
    fq2Add(num, den, num);
    fq2Double(den, p + 64);
    fq2Inv(den, den);
    fq2Mul(lam, num, den);
  } else {
    fq2Sub(num, q + 64, p + 64);
    fq2Sub(den, q, p);
    fq2Inv(den, den);
    fq2Mul(lam, num, den);
  }

  fq2Sqr(rx, lam);
  fq2Sub(rx, rx, p);
  fq2Sub(rx, rx, q);

  fq2Sub(ry, p, rx);
  fq2Mul(ry, lam, ry);
  fq2Sub(ry, ry, p + 64);

  fq2Copy(d, rx);
  fq2Copy(d + 64, ry);
}

export function g2MulAffMont(dAff: usize, pAff: usize, sMont: usize): void {
  frFromMont(SCALAR_NORM, sMont);
  const acc = G2_T + 384;
  memory.fill(acc, 0, G2_AFF_BYTES);
  for (let limb: i32 = 3; limb >= 0; limb--) {
    const w = load<u64>(SCALAR_NORM + (<usize>limb << 3));
    for (let bit: i32 = 63; bit >= 0; bit--) {
      if (!g2AffIsInf(acc)) {
        g2AffAdd(acc, acc, acc);
      }
      if (((w >> <u64>bit) & 1) != 0) {
        g2AffAdd(acc, acc, pAff);
      }
    }
  }
  g2AffCopy(dAff, acc);
}
