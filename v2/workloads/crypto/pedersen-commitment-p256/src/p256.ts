// NIST P-256 Jacobian point arithmetic, hash-to-curve generators, and Shamir-trick MSM.

import {
  B_PTR, GX_PTR, GY_PTR, N_PTR, P_PTR,
  cmp256, feCopy, feEq, feIsZero, feOne, feZero,
  fpAdd, fpInv, fpMul, fpNeg, fpSq, fpSqrt, fpSub, sub256,
} from "./fp256";
import { sha256ShortToLimbs } from "./sha256";

// Each Jacobian point is 96 bytes: X (32), Y (32), Z (32).
export const PT_BYTES: i32 = 96;
export const PT_X: usize = 0;
export const PT_Y: usize = 32;
export const PT_Z: usize = 64;

// Scratch Jacobian coordinates for point doubling / addition
const T1: usize = memory.data(32);
const T2: usize = memory.data(32);
const T3: usize = memory.data(32);
const T4: usize = memory.data(32);
const U1: usize = memory.data(32);
const U2: usize = memory.data(32);
const S1: usize = memory.data(32);
const S2: usize = memory.data(32);
const H_VAL: usize = memory.data(32);
const R_VAL: usize = memory.data(32);
const HH_VAL: usize = memory.data(32);
const HHH_VAL: usize = memory.data(32);
const V_VAL: usize = memory.data(32);
const TMP_PT: usize = memory.data(96);
const SEED_BUF: usize = memory.data(32);

@inline
export function ptCopy(dst: usize, src: usize): void {
  feCopy(dst + PT_X, src + PT_X);
  feCopy(dst + PT_Y, src + PT_Y);
  feCopy(dst + PT_Z, src + PT_Z);
}

@inline
export function ptSetInfinity(pt: usize): void {
  feOne(pt + PT_X);
  feOne(pt + PT_Y);
  feZero(pt + PT_Z);
}

@inline
export function ptIsInfinity(pt: usize): bool {
  return feIsZero(pt + PT_Z);
}

export function ptSetGenerator(pt: usize): void {
  feCopy(pt + PT_X, GX_PTR);
  feCopy(pt + PT_Y, GY_PTR);
  feOne(pt + PT_Z);
}

// Jacobian point doubling for a = -3 (P-256):
// delta = Z^2, gamma = Y^2, beta = X*gamma, alpha = 3*(X - delta)*(X + delta)
// X3 = alpha^2 - 8*beta, Z3 = (Y + Z)^2 - gamma - delta, Y3 = alpha*(4*beta - X3) - 8*gamma^2
export function ptDouble(out: usize, p: usize): void {
  if (ptIsInfinity(p) || feIsZero(p + PT_Y)) {
    ptSetInfinity(out);
    return;
  }

  const x = p + PT_X;
  const y = p + PT_Y;
  const z = p + PT_Z;

  fpSq(T1, z);           // delta = Z^2
  fpSq(T2, y);           // gamma = Y^2
  fpMul(T3, x, T2);      // beta = X * gamma

  fpSub(U1, x, T1);      // X - delta
  fpAdd(U2, x, T1);      // X + delta
  fpMul(T4, U1, U2);     // (X - delta)*(X + delta)
  fpAdd(R_VAL, T4, T4);
  fpAdd(R_VAL, R_VAL, T4); // alpha = 3*(X-delta)*(X+delta)

  // 4*beta and 8*beta
  fpAdd(S1, T3, T3);     // 2*beta
  fpAdd(S1, S1, S1);     // 4*beta
  fpAdd(S2, S1, S1);     // 8*beta

  // X3 = alpha^2 - 8*beta
  fpSq(U1, R_VAL);
  fpSub(TMP_PT + PT_X, U1, S2);

  // Z3 = (Y + Z)^2 - gamma - delta
  fpAdd(U2, y, z);
  fpSq(U2, U2);
  fpSub(U2, U2, T2);
  fpSub(TMP_PT + PT_Z, U2, T1);

  // Y3 = alpha*(4*beta - X3) - 8*gamma^2
  fpSub(U1, S1, TMP_PT + PT_X);
  fpMul(U1, R_VAL, U1);
  fpSq(T2, T2);          // gamma^2
  fpAdd(T2, T2, T2);     // 2*gamma^2
  fpAdd(T2, T2, T2);     // 4*gamma^2
  fpAdd(T2, T2, T2);     // 8*gamma^2
  fpSub(TMP_PT + PT_Y, U1, T2);

  ptCopy(out, TMP_PT);
}

// Complete Jacobian addition: out = p + q
export function ptAdd(out: usize, p: usize, q: usize): void {
  if (ptIsInfinity(p)) {
    ptCopy(out, q);
    return;
  }
  if (ptIsInfinity(q)) {
    ptCopy(out, p);
    return;
  }

  fpSq(T1, p + PT_Z);    // Z1^2
  fpSq(T2, q + PT_Z);    // Z2^2
  fpMul(U1, p + PT_X, T2); // U1 = X1 * Z2^2
  fpMul(U2, q + PT_X, T1); // U2 = X2 * Z1^2

  fpMul(T3, q + PT_Z, T2); // Z2^3
  fpMul(S1, p + PT_Y, T3); // S1 = Y1 * Z2^3
  fpMul(T4, p + PT_Z, T1); // Z1^3
  fpMul(S2, q + PT_Y, T4); // S2 = Y2 * Z1^3

  if (feEq(U1, U2)) {
    if (feEq(S1, S2)) {
      ptDouble(out, p);
    } else {
      ptSetInfinity(out);
    }
    return;
  }

  fpSub(H_VAL, U2, U1);  // H = U2 - U1
  fpSub(R_VAL, S2, S1);  // R = S2 - S1
  fpSq(HH_VAL, H_VAL);   // H^2
  fpMul(HHH_VAL, HH_VAL, H_VAL); // H^3
  fpMul(V_VAL, U1, HH_VAL); // V = U1 * H^2

  // X3 = R^2 - H^3 - 2*V
  fpSq(T1, R_VAL);
  fpSub(T1, T1, HHH_VAL);
  fpSub(T1, T1, V_VAL);
  fpSub(TMP_PT + PT_X, T1, V_VAL);

  // Y3 = R*(V - X3) - S1*H^3
  fpSub(T2, V_VAL, TMP_PT + PT_X);
  fpMul(T2, R_VAL, T2);
  fpMul(T3, S1, HHH_VAL);
  fpSub(TMP_PT + PT_Y, T2, T3);

  // Z3 = Z1 * Z2 * H
  fpMul(T4, p + PT_Z, q + PT_Z);
  fpMul(TMP_PT + PT_Z, T4, H_VAL);

  ptCopy(out, TMP_PT);
}

export function ptNeg(out: usize, p: usize): void {
  ptCopy(out, p);
  fpNeg(out + PT_Y, p + PT_Y);
}

export function ptToAffine(xOut: usize, yOut: usize, p: usize): bool {
  if (ptIsInfinity(p)) {
    feZero(xOut);
    feZero(yOut);
    return false;
  }
  fpInv(T1, p + PT_Z);
  fpSq(T2, T1);
  fpMul(T3, T2, T1);
  fpMul(xOut, p + PT_X, T2);
  fpMul(yOut, p + PT_Y, T3);
  return true;
}

export function ptEqual(p: usize, q: usize): bool {
  const pInf = ptIsInfinity(p);
  const qInf = ptIsInfinity(q);
  if (pInf || qInf) return pInf && qInf;

  fpSq(T1, p + PT_Z);
  fpSq(T2, q + PT_Z);
  fpMul(U1, p + PT_X, T2);
  fpMul(U2, q + PT_X, T1);
  if (!feEq(U1, U2)) return false;

  fpMul(T3, q + PT_Z, T2);
  fpMul(S1, p + PT_Y, T3);
  fpMul(T4, p + PT_Z, T1);
  fpMul(S2, q + PT_Y, T4);
  return feEq(S1, S2);
}

export function ptIsOnCurveAffine(x: usize, y: usize): bool {
  fpSq(T1, y);           // y^2
  fpSq(T2, x);
  fpMul(T2, T2, x);      // x^3
  fpAdd(T3, x, x);
  fpAdd(T3, T3, x);      // 3x
  fpSub(T2, T2, T3);
  fpAdd(T2, T2, B_PTR);  // x^3 - 3x + b
  return feEq(T1, T2);
}

// Hash-and-check generator derivation: "P256-PED" || domain || index || ctr
export function deriveGenerator(outPt: usize, domain: u8, index: u8): void {
  // Tag: "P256-PED" (8 bytes) + domain + index + counter (u16) = 12 bytes
  store<u32>(SEED_BUF, 0x36353250);      // "P256"
  store<u32>(SEED_BUF + 4, 0x4445502d);  // "-PED"
  store<u8>(SEED_BUF + 8, domain);
  store<u8>(SEED_BUF + 9, index);

  for (let ctr: u32 = 0; ctr < 256; ctr++) {
    store<u8>(SEED_BUF + 10, <u8>(ctr & 0xff));
    store<u8>(SEED_BUF + 11, <u8>(ctr >> 8));
    sha256ShortToLimbs(SEED_BUF, 12, outPt + PT_X);
    if (cmp256(outPt + PT_X, P_PTR) >= 0) {
      sub256(outPt + PT_X, outPt + PT_X, P_PTR);
    }
    // rhs = x^3 - 3x + b
    fpSq(T1, outPt + PT_X);
    fpMul(T1, T1, outPt + PT_X);
    fpAdd(T2, outPt + PT_X, outPt + PT_X);
    fpAdd(T2, T2, outPt + PT_X);
    fpSub(T1, T1, T2);
    fpAdd(T1, T1, B_PTR);

    if (fpSqrt(outPt + PT_Y, T1)) {
      // Canonical even-Y sign choice
      if ((load<u32>(outPt + PT_Y) & 1) != 0) {
        fpNeg(outPt + PT_Y, outPt + PT_Y);
      }
      feOne(outPt + PT_Z);
      return;
    }
  }
  unreachable();
}

// Classic 2-point Shamir's trick: out = k1 * P1 + k2 * P2
const SHAMIR2_TBL: usize = memory.data(4 * PT_BYTES);
const SHAMIR2_ACC: usize = memory.data(PT_BYTES);

export function ptShamir2(out: usize, k1: usize, p1: usize, k2: usize, p2: usize): void {
  ptSetInfinity(SHAMIR2_TBL + 0 * PT_BYTES);
  ptCopy(SHAMIR2_TBL + 1 * PT_BYTES, p1);
  ptCopy(SHAMIR2_TBL + 2 * PT_BYTES, p2);
  ptAdd(SHAMIR2_TBL + 3 * PT_BYTES, p1, p2);

  ptSetInfinity(SHAMIR2_ACC);
  for (let wordIdx: i32 = 7; wordIdx >= 0; wordIdx--) {
    const w1 = load<u32>(k1 + (<usize>wordIdx << 2));
    const w2 = load<u32>(k2 + (<usize>wordIdx << 2));
    for (let bit: i32 = 31; bit >= 0; bit--) {
      if (!ptIsInfinity(SHAMIR2_ACC)) {
        ptDouble(SHAMIR2_ACC, SHAMIR2_ACC);
      }
      const idx = (((w1 >> bit) & 1) | (((w2 >> bit) & 1) << 1));
      if (idx != 0) {
        ptAdd(SHAMIR2_ACC, SHAMIR2_ACC, SHAMIR2_TBL + (<usize>idx * PT_BYTES));
      }
    }
  }
  ptCopy(out, SHAMIR2_ACC);
}

// Single scalar multiplication out = k * P (calls Shamir with 0*O or standard double-and-add)
export function ptScalarMul(out: usize, k: usize, p: usize): void {
  ptSetInfinity(SHAMIR2_ACC);
  for (let wordIdx: i32 = 7; wordIdx >= 0; wordIdx--) {
    const w = load<u32>(k + (<usize>wordIdx << 2));
    for (let bit: i32 = 31; bit >= 0; bit--) {
      if (!ptIsInfinity(SHAMIR2_ACC)) {
        ptDouble(SHAMIR2_ACC, SHAMIR2_ACC);
      }
      if (((w >> bit) & 1) != 0) {
        ptAdd(SHAMIR2_ACC, SHAMIR2_ACC, p);
      }
    }
  }
  ptCopy(out, SHAMIR2_ACC);
}
