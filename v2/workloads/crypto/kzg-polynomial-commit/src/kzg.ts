// Kate-Zaverucha-Goldberg (KZG) polynomial commitment, synthetic division, and pairing verification over BN254.
import {
  FE_BYTES, FR_ONE, FQ_ONE,
  feZero, feCopy, feLoadStatic, feIsZero,
  frAdd, frMul, frToMont
} from "./field";
import {
  G1_AFF_BYTES, G1_JAC_BYTES, G2_AFF_BYTES,
  g1GenAff, g1JacSetInf, g1JacAddMixed, g1AffFromJac, g1AffNeg, g1AffOnCurve,
  g1MulGenMont, g1MsmMont, g2GenAff, g2AffNeg, g2AffAdd, g2MulAffMont
} from "./curve";
import { pairingCheck2 } from "./pairing";

export const MAX_DEGREE: usize = 255;
export const NUM_COEFFS: usize = 256;

export const SRS_G1: usize = memory.data(256 * 64);
export const SRS_G2_GEN: usize = memory.data(128);
export const SRS_G2_TAU: usize = memory.data(128);

const Q_BUF: usize = memory.data(256 * 32);
const KZG_SCRATCH: usize = memory.data(512);

export function kzgSetup(tauSeed0: u64, tauSeed1: u64): void {
  const tauRaw = KZG_SCRATCH;
  const tauMont = KZG_SCRATCH + 32;
  const powTau = KZG_SCRATCH + 64;

  feZero(tauRaw);
  store<u64>(tauRaw, tauSeed0, 0);
  store<u64>(tauRaw, tauSeed1, 8);
  frToMont(tauMont, tauRaw);

  g2GenAff(SRS_G2_GEN);
  g2MulAffMont(SRS_G2_TAU, SRS_G2_GEN, tauMont);

  feLoadStatic(powTau, FR_ONE);
  for (let i: usize = 0; i < NUM_COEFFS; i++) {
    g1MulGenMont(SRS_G1 + i * G1_AFF_BYTES, powTau);
    frMul(powTau, powTau, tauMont);
  }
}

export function polyEvalMont(coeffsMont: usize, len: usize, zMont: usize, yOut: usize): void {
  feZero(yOut);
  const tmp = KZG_SCRATCH;
  for (let i: i32 = <i32>len - 1; i >= 0; i--) {
    frMul(tmp, yOut, zMont);
    frAdd(yOut, tmp, coeffsMont + <usize>i * FE_BYTES);
  }
}

export function kzgComputeQuotient(
  coeffsMont: usize,
  len: usize,
  zMont: usize,
  yOut: usize,
  qOut: usize
): void {
  if (len == 0) {
    feZero(yOut);
    return;
  }
  const rem = KZG_SCRATCH;
  const tmp = KZG_SCRATCH + 32;
  feCopy(rem, coeffsMont + (len - 1) * FE_BYTES);
  feZero(qOut + (len - 1) * FE_BYTES);

  for (let i: i32 = <i32>len - 2; i >= 0; i--) {
    const off: usize = <usize>i * FE_BYTES;
    feCopy(qOut + off, rem);
    frMul(tmp, rem, zMont);
    frAdd(rem, coeffsMont + off, tmp);
  }
  feCopy(yOut, rem);
}

export function kzgCommit(coeffsMont: usize, len: usize, commitOut: usize): void {
  g1MsmMont(commitOut, SRS_G1, coeffsMont, len);
}

export function kzgOpen(
  coeffsMont: usize,
  len: usize,
  zMont: usize,
  yOut: usize,
  proofOut: usize
): void {
  kzgComputeQuotient(coeffsMont, len, zMont, yOut, Q_BUF);
  g1MsmMont(proofOut, SRS_G1, Q_BUF, len - 1);
}

export function kzgVerify(
  commitAff: usize,
  zMont: usize,
  yMont: usize,
  proofAff: usize
): bool {
  if (!g1AffOnCurve(commitAff) || !g1AffOnCurve(proofAff)) {
    return false;
  }

  const yG1 = KZG_SCRATCH;           // 64
  const negYG1 = KZG_SCRATCH + 64;   // 64
  const jac = KZG_SCRATCH + 128;     // 96
  const p1 = KZG_SCRATCH + 224;      // 64
  const negPi = KZG_SCRATCH + 288;   // 64
  const zG2 = KZG_SCRATCH + 352;     // 128? wait: expand KZG_SCRATCH or use dedicated static slots!
  // Let's use dedicated static buffers below to avoid overlap!
  return kzgVerifyImpl(commitAff, zMont, yMont, proofAff);
}

const V_YG1: usize = memory.data(64);
const V_NEGY: usize = memory.data(64);
const V_JAC: usize = memory.data(96);
const V_P1: usize = memory.data(64);
const V_NEGPI: usize = memory.data(64);
const V_ZG2: usize = memory.data(128);
const V_NEGZG2: usize = memory.data(128);
const V_Q2: usize = memory.data(128);

function kzgVerifyImpl(
  commitAff: usize,
  zMont: usize,
  yMont: usize,
  proofAff: usize
): bool {
  // P1 = C - [y]G1
  g1MulGenMont(V_YG1, yMont);
  g1AffNeg(V_NEGY, V_YG1);
  g1JacSetInf(V_JAC);
  if (!(feIsZero(commitAff) && feIsZero(commitAff + 32))) {
    feCopy(V_JAC, commitAff);
    feCopy(V_JAC + 32, commitAff + 32);
    feLoadStatic(V_JAC + 64, FQ_ONE);
  }
  g1JacAddMixed(V_JAC, V_JAC, V_NEGY);
  g1AffFromJac(V_P1, V_JAC);

  // P2 = -pi
  g1AffNeg(V_NEGPI, proofAff);

  // Q2 = [tau]G2 - [z]G2
  g2MulAffMont(V_ZG2, SRS_G2_GEN, zMont);
  g2AffNeg(V_NEGZG2, V_ZG2);
  g2AffAdd(V_Q2, SRS_G2_TAU, V_NEGZG2);

  return pairingCheck2(V_P1, SRS_G2_GEN, V_NEGPI, V_Q2);
}
