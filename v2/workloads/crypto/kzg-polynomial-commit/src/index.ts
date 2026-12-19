import "./abort";
import {
  FE_BYTES, FR_ONE,
  feZero, feCopy, feLoadStatic, feEq,
  frAdd, frMul, frInv, frToMont, frFromMont, fqFromMont
} from "./field";
import {
  G1_AFF_BYTES, g1GenAff, g1AffNeg, g1MulGenMont, g2GenAff, g2AffNeg, g2MulAffMont
} from "./curve";
import { pairingCheck2 } from "./pairing";
import {
  NUM_COEFFS, kzgSetup, polyEvalMont, kzgCommit, kzgOpen, kzgVerify
} from "./kzg";

const POLY_BUF: usize = memory.data(256 * 32);
const COMMIT_BUF: usize = memory.data(64);
const PROOF_BUF: usize = memory.data(64);
const Z_BUF: usize = memory.data(32);
const Y_BUF: usize = memory.data(32);
const Y_CHECK: usize = memory.data(32);
const NORM_BUF: usize = memory.data(64);

@inline
function fnv1aU64(h: u64, v: u64): u64 {
  for (let s: u32 = 0; s < 64; s += 8) {
    h ^= (v >> s) & 0xff;
    h *= 1099511628211;
  }
  return h;
}

function hashBytes(h: u64, ptr: usize, len: usize): u64 {
  for (let i: usize = 0; i < len; i += 8) {
    h = fnv1aU64(h, load<u64>(ptr + i));
  }
  return h;
}

function verifyKat(): u32 {
  const aRaw = memory.data(32);
  const bRaw = memory.data(32);
  const aMont = memory.data(32);
  const bMont = memory.data(32);
  const abMont = memory.data(32);

  // 1. Field inverse sanity: a * a^-1 == 1 in Fr
  feZero(aRaw);
  store<u64>(aRaw, 0x123456789abcdef1, 0);
  store<u64>(aRaw, 0x0fedcba987654321, 8);
  frToMont(aMont, aRaw);
  frInv(bMont, aMont);
  frMul(abMont, aMont, bMont);
  feLoadStatic(bRaw, FR_ONE);
  if (!feEq(abMont, bRaw)) return 0xDEAD0001;

  // 2. Pairing bilinearity check: e([7]G1, [13]G2) * e(-[91]G1, G2) == 1
  const g1 = memory.data(64);
  const g2 = memory.data(128);
  const p1 = memory.data(64);
  const q1 = memory.data(128);
  const p2 = memory.data(64);
  const negP2 = memory.data(64);
  g1GenAff(g1);
  g2GenAff(g2);

  feZero(aRaw); store<u64>(aRaw, 7, 0); frToMont(aMont, aRaw);
  feZero(bRaw); store<u64>(bRaw, 13, 0); frToMont(bMont, bRaw);
  frMul(abMont, aMont, bMont);

  g1MulGenMont(p1, aMont);
  g2MulAffMont(q1, g2, bMont);
  g1MulGenMont(p2, abMont);
  g1AffNeg(negP2, p2);
  if (!pairingCheck2(p1, q1, negP2, g2)) return 0xDEAD0002;

  // Verify wrong pairing fails
  feZero(aRaw); store<u64>(aRaw, 92, 0); frToMont(aMont, aRaw);
  g1MulGenMont(p2, aMont);
  g1AffNeg(negP2, p2);
  if (pairingCheck2(p1, q1, negP2, g2)) return 0xDEAD0003;

  // 3. Trusted setup SRS for degree-255 polynomials
  kzgSetup(0x9e3779b97f4a7c15, 0x243f6a8885a308d3);

  // Build deterministic degree-255 polynomial
  for (let i: usize = 0; i < NUM_COEFFS; i++) {
    feZero(aRaw);
    store<u64>(aRaw, (<u64>i + 1) * 0x9e3779b97f4a7c15, 0);
    store<u64>(aRaw, (<u64>i ^ 0x55) * 0xbf58476d1ce4e5b9, 8);
    frToMont(POLY_BUF + i * FE_BYTES, aRaw);
  }

  kzgCommit(POLY_BUF, NUM_COEFFS, COMMIT_BUF);

  feZero(aRaw);
  store<u64>(aRaw, 0x3c6ef372fe94f82b, 0);
  frToMont(Z_BUF, aRaw);

  kzgOpen(POLY_BUF, NUM_COEFFS, Z_BUF, Y_BUF, PROOF_BUF);
  polyEvalMont(POLY_BUF, NUM_COEFFS, Z_BUF, Y_CHECK);
  if (!feEq(Y_BUF, Y_CHECK)) return 0xDEAD0004;

  if (!kzgVerify(COMMIT_BUF, Z_BUF, Y_BUF, PROOF_BUF)) return 0xDEAD0005;

  // Tampered evaluation y + 1 must fail KZG verification
  feLoadStatic(bRaw, FR_ONE);
  frAdd(Y_CHECK, Y_BUF, bRaw);
  if (kzgVerify(COMMIT_BUF, Z_BUF, Y_CHECK, PROOF_BUF)) return 0xDEAD0006;

  return 0;
}

export function benchmark(): u64 {
  const err = verifyKat();
  if (err != 0) return <u64>err;

  let acc: u64 = 14695981039346656037;
  let rng: u64 = 0x3c6ef372fe94f82a;

  // Commit, open, and verify 3 distinct degree-255 polynomials across challenge points
  const coeffRaw = memory.data(32);
  for (let round: u32 = 0; round < 3; round++) {
    for (let i: usize = 0; i < NUM_COEFFS; i++) {
      rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17;
      const lo = rng;
      rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17;
      const hi = rng;
      feZero(coeffRaw);
      store<u64>(coeffRaw, lo, 0);
      store<u64>(coeffRaw, hi, 8);
      frToMont(POLY_BUF + i * FE_BYTES, coeffRaw);
    }

    kzgCommit(POLY_BUF, NUM_COEFFS, COMMIT_BUF);

    // Normalize affine commitment out of Montgomery to hash canonical coordinates
    fqFromMont(NORM_BUF, COMMIT_BUF);
    fqFromMont(NORM_BUF + 32, COMMIT_BUF + 32);
    acc = hashBytes(acc, NORM_BUF, 64);

    // Open and verify at 2 challenge points per polynomial
    for (let k: u32 = 0; k < 2; k++) {
      rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17;
      feZero(coeffRaw);
      store<u64>(coeffRaw, rng, 0);
      frToMont(Z_BUF, coeffRaw);

      kzgOpen(POLY_BUF, NUM_COEFFS, Z_BUF, Y_BUF, PROOF_BUF);
      if (!kzgVerify(COMMIT_BUF, Z_BUF, Y_BUF, PROOF_BUF)) {
        return 0xDEAD0007;
      }

      frFromMont(NORM_BUF, Y_BUF);
      acc = hashBytes(acc, NORM_BUF, 32);
      fqFromMont(NORM_BUF, PROOF_BUF);
      fqFromMont(NORM_BUF + 32, PROOF_BUF + 32);
      acc = hashBytes(acc, NORM_BUF, 64);
    }
  }

  return acc;
}
