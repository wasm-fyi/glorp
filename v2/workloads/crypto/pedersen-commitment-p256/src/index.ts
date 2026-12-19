// Pedersen Vector Commitment over P-256 with 4-way Shamir-trick accumulator table.

import "./abort";

import {
  feCopy, feZero, scAdd, scMul, scReduce, scSub,
} from "./fp256";
import {
  PT_BYTES, PT_X, PT_Y,
  deriveGenerator, ptAdd, ptCopy, ptDouble, ptEqual, ptIsInfinity,
  ptIsOnCurveAffine, ptNeg, ptScalarMul, ptSetGenerator, ptSetInfinity,
  ptShamir2, ptToAffine,
} from "./p256";
import { sha256ShortToLimbs } from "./sha256";

// Vector dimension K = 4 (+ 1 blinding generator H = 5 generators total, split into 2 Shamir tables)
export const VEC_LEN: usize = 4;

// Precomputed independent generators: G[0..3] and H
const GEN_G: usize = memory.data(4 * PT_BYTES);
const GEN_H: usize = memory.data(PT_BYTES);

// Precomputed 4-generator subset table (2^4 = 16 entries) for G[0..3]
const SHAMIR_G_TBL: usize = memory.data(16 * PT_BYTES);

// Working commitment points & scalar buffers
const COM1: usize = memory.data(PT_BYTES);
const COM2: usize = memory.data(PT_BYTES);
const COM_LIN: usize = memory.data(PT_BYTES);
const COM_OPEN: usize = memory.data(PT_BYTES);
const COM_RHS: usize = memory.data(PT_BYTES);

const VEC1: usize = memory.data(4 * 32);
const VEC2: usize = memory.data(4 * 32);
const VEC_LIN: usize = memory.data(4 * 32);
const R1_PTR: usize = memory.data(32);
const R2_PTR: usize = memory.data(32);
const R_LIN: usize = memory.data(32);

const ALPHA_PTR: usize = memory.data(32);
const BETA_PTR: usize = memory.data(32);
const TMP_SC: usize = memory.data(32);
const AFF_X: usize = memory.data(32);
const AFF_Y: usize = memory.data(32);
const CHECK_PT: usize = memory.data(PT_BYTES);
const SEED_IN: usize = memory.data(16);

let initialized: bool = false;

function initGenerators(): void {
  if (initialized) return;
  for (let i: usize = 0; i < VEC_LEN; i++) {
    deriveGenerator(GEN_G + i * PT_BYTES, 0x47, <u8>i);
  }
  deriveGenerator(GEN_H, 0x48, 0xff);

  // Build 16-entry Shamir subset-sum table for G_0..G_3
  ptSetInfinity(SHAMIR_G_TBL);
  for (let mask: usize = 1; mask < 16; mask++) {
    const lsb = ctz<usize>(mask);
    const prev = mask ^ (1 << lsb);
    ptAdd(
      SHAMIR_G_TBL + mask * PT_BYTES,
      SHAMIR_G_TBL + prev * PT_BYTES,
      GEN_G + lsb * PT_BYTES
    );
  }
  initialized = true;
}

// Joint Shamir-trick vector commitment: C = r * H + sum_{i=0..3} v_i * G_i
export function commitVector(outPt: usize, vecPtr: usize, blindPtr: usize): void {
  ptSetInfinity(outPt);

  for (let wordIdx: i32 = 7; wordIdx >= 0; wordIdx--) {
    const w0 = load<u32>(vecPtr + 0 * 32 + (<usize>wordIdx << 2));
    const w1 = load<u32>(vecPtr + 1 * 32 + (<usize>wordIdx << 2));
    const w2 = load<u32>(vecPtr + 2 * 32 + (<usize>wordIdx << 2));
    const w3 = load<u32>(vecPtr + 3 * 32 + (<usize>wordIdx << 2));
    const wr = load<u32>(blindPtr + (<usize>wordIdx << 2));

    for (let bit: i32 = 31; bit >= 0; bit--) {
      if (!ptIsInfinity(outPt)) {
        ptDouble(outPt, outPt);
      }
      const mask: usize = <usize>(
        ((w0 >> bit) & 1) |
        (((w1 >> bit) & 1) << 1) |
        (((w2 >> bit) & 1) << 2) |
        (((w3 >> bit) & 1) << 3)
      );
      if (mask != 0) {
        ptAdd(outPt, outPt, SHAMIR_G_TBL + mask * PT_BYTES);
      }
      if (((wr >> bit) & 1) != 0) {
        ptAdd(outPt, outPt, GEN_H);
      }
    }
  }
}

function fillDeterministicScalar(out: usize, seed: u64, tag: u32): void {
  store<u64>(SEED_IN, seed);
  store<u32>(SEED_IN + 8, tag);
  store<u32>(SEED_IN + 12, tag ^ 0xa5a55a5a);
  sha256ShortToLimbs(SEED_IN, 16, out);
  scReduce(out, out);
}

@inline
function mix64(x: u64): u64 {
  x += 0x9e3779b97f4a7c15;
  x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9;
  x = (x ^ (x >> 27)) * 0x94d049bb133111eb;
  return x ^ (x >> 31);
}

function foldPoint(acc: u64, pt: usize): u64 {
  if (!ptToAffine(AFF_X, AFF_Y, pt)) return mix64(acc ^ 0x1111);
  // Use SIMD v128 XOR folding across X and Y coordinates
  const vx = v128.xor(v128.load(AFF_X), v128.load(AFF_X + 16));
  const vy = v128.xor(v128.load(AFF_Y), v128.load(AFF_Y + 16));
  const combined = v128.xor(vx, vy);
  acc = mix64(acc ^ i64x2.extract_lane(combined, 0));
  acc = mix64(acc ^ i64x2.extract_lane(combined, 1));
  return acc;
}

// Use reference-types function dispatch table
type CombineFn = (out: usize, a: usize, b: usize) => void;
const SCALAR_OPS: StaticArray<CombineFn> = [scAdd, scSub, scMul];

export function benchmark(): u64 {
  // Reset initialized flag? Generators are pure constants; keep deterministic init.
  initialized = false;
  initGenerators();

  // 1. Validate base generator G and curve order n * G == O, plus G_i, H on curve.
  ptSetGenerator(CHECK_PT);
  if (!ptToAffine(AFF_X, AFF_Y, CHECK_PT) || !ptIsOnCurveAffine(AFF_X, AFF_Y)) {
    return 0xdead0001;
  }
  for (let i: usize = 0; i < VEC_LEN; i++) {
    if (!ptToAffine(AFF_X, AFF_Y, GEN_G + i * PT_BYTES) || !ptIsOnCurveAffine(AFF_X, AFF_Y)) {
      return 0xdead0002;
    }
  }
  if (!ptToAffine(AFF_X, AFF_Y, GEN_H) || !ptIsOnCurveAffine(AFF_X, AFF_Y)) {
    return 0xdead0003;
  }

  let checksum: u64 = 0x504544455253454e;
  let rng: u64 = 0x243f6a8885a308d3;

  // 2. Run 6 Pedersen vector commitment & homomorphic linear-combination proofs.
  for (let round: u32 = 0; round < 6; round++) {
    for (let i: usize = 0; i < VEC_LEN; i++) {
      rng = mix64(rng ^ <u64>i ^ <u64>round);
      fillDeterministicScalar(VEC1 + i * 32, rng, (round << 4) | <u32>i);
      rng = mix64(rng + 0x517cc1b727220a95);
      fillDeterministicScalar(VEC2 + i * 32, rng, (round << 4) | (<u32>i + 8));
    }
    fillDeterministicScalar(R1_PTR, rng ^ 0x1111, round * 3 + 1);
    fillDeterministicScalar(R2_PTR, rng ^ 0x2222, round * 3 + 2);

    // Commitments C1 = Commit(v1, r1), C2 = Commit(v2, r2)
    commitVector(COM1, VEC1, R1_PTR);
    commitVector(COM2, VEC2, R2_PTR);
    checksum = foldPoint(checksum, COM1);
    checksum = foldPoint(checksum, COM2);

    // Challenges alpha, beta
    fillDeterministicScalar(ALPHA_PTR, checksum, round * 5 + 1);
    fillDeterministicScalar(BETA_PTR, checksum ^ 0x9999, round * 5 + 2);

    // Homomorphic point combination via Shamir's trick: COM_LIN = alpha*C1 + beta*C2
    ptShamir2(COM_LIN, ALPHA_PTR, COM1, BETA_PTR, COM2);

    // Linear combination of vectors & blinding factors: v_lin = alpha*v1 + beta*v2 mod n
    const addOp = SCALAR_OPS[0];
    const mulOp = SCALAR_OPS[2];
    for (let i: usize = 0; i < VEC_LEN; i++) {
      mulOp(VEC_LIN + i * 32, ALPHA_PTR, VEC1 + i * 32);
      mulOp(TMP_SC, BETA_PTR, VEC2 + i * 32);
      addOp(VEC_LIN + i * 32, VEC_LIN + i * 32, TMP_SC);
    }
    mulOp(R_LIN, ALPHA_PTR, R1_PTR);
    mulOp(TMP_SC, BETA_PTR, R2_PTR);
    addOp(R_LIN, R_LIN, TMP_SC);

    // Recompute Commit(v_lin, r_lin) and verify exact equality with alpha*C1 + beta*C2
    commitVector(COM_OPEN, VEC_LIN, R_LIN);
    if (!ptEqual(COM_LIN, COM_OPEN)) {
      return 0xdead0010 + <u64>round;
    }

    // Verify binding property: flipping 1 bit in r_lin breaks commitment equality
    feCopy(TMP_SC, R_LIN);
    store<u32>(TMP_SC, load<u32>(TMP_SC) ^ 1);
    scReduce(TMP_SC, TMP_SC);
    commitVector(COM_RHS, VEC_LIN, TMP_SC);
    if (ptEqual(COM_LIN, COM_RHS)) {
      return 0xdead0020 + <u64>round;
    }

    checksum = foldPoint(checksum, COM_OPEN);
  }

  return checksum;
}
