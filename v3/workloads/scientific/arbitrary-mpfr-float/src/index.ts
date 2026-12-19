// Entry point for 256-bit MPFR arbitrary-precision floating-point benchmark.
import "./abort";
import { arenaReset, slotPtr } from "./arena";
import {
  mpfrAdd,
  mpfrDiv,
  mpfrFromF64,
  mpfrFromI64,
  mpfrMul,
  mpfrSub,
  mpfrToF64,
} from "./mpfr_arith";
import {
  mpfrAgm,
  mpfrComputePi,
  mpfrCordicSinCos,
  mpfrExp,
  mpfrInitCordicTable,
  mpfrInvSqrt,
  mpfrLn,
  mpfrMulPow2,
  mpfrSqrt,
} from "./mpfr_elem";
import { simdSlotChecksum } from "./simd_limbs";

export function benchmark(): u64 {
  arenaReset();

  const sPi = 0;
  const sGain = 1;
  const sTwo = 2;
  const sThree = 3;
  const sFive = 4;
  const sSqrt2 = 5;
  const sInvSqrt3 = 6;
  const sPhi = 7;
  const sOne = 8;
  const sLn2 = 9;
  const sExp1 = 10;
  const sRamanujan = 11;
  const s163 = 12;
  const sSqrt163 = 13;
  const sArg = 14;
  const sSin = 15;
  const sCos = 16;
  const sNormCheck = 17;
  const sAgm = 18;
  const sSeven = 19;
  const sInvSqrt7 = 20;
  const sLnPi = 21;

  mpfrFromI64(sOne, 1);
  mpfrFromI64(sTwo, 2);
  mpfrFromI64(sThree, 3);
  mpfrFromI64(sFive, 5);
  mpfrFromI64(sSeven, 7);
  mpfrFromI64(s163, 163);

  // 1. Compute 256-bit pi via Brent-Salamin / Gauss-Legendre AGM
  mpfrComputePi(sPi);

  // 2. Newton reciprocal sqrt & golden ratio
  mpfrSqrt(sSqrt2, sTwo);
  mpfrInvSqrt(sInvSqrt3, sThree);
  mpfrInvSqrt(sInvSqrt7, sSeven);
  mpfrSqrt(sPhi, sFive);
  mpfrAdd(sPhi, sPhi, sOne);
  mpfrMulPow2(sPhi, sPhi, -1); // (1 + sqrt(5)) / 2

  // 3. AGM(1, sqrt(2)) (Gauss's constant reciprocal) and ln(2), ln(pi), exp(1)
  mpfrAgm(sAgm, sOne, sSqrt2);
  mpfrLn(sLn2, sTwo);
  mpfrLn(sLnPi, sPi);
  mpfrExp(sExp1, sOne);

  // 4. Ramanujan's near-integer constant: exp(pi * sqrt(163)) ≈ 262537412640768743.99999999999925
  mpfrSqrt(sSqrt163, s163);
  mpfrMul(sArg, sPi, sSqrt163);
  mpfrExp(sRamanujan, sArg);

  // 5. CORDIC sin & cos over 5 angles in [0, pi/2] and verify sin^2 + cos^2 == 1
  mpfrInitCordicTable(sGain, sPi);

  let h: u64 = 14695981039346656037;
  const angles: StaticArray<f64> = [0.25, 0.5235987755982988, 0.7853981633974483, 1.0471975511965976, 1.35];
  for (let i: i32 = 0; i < angles.length; i++) {
    mpfrFromF64(sArg, unchecked(angles[i]));
    mpfrCordicSinCos(sSin, sCos, sArg, sGain);
    mpfrMul(sNormCheck, sSin, sSin);
    mpfrMul(sArg, sCos, sCos);
    mpfrAdd(sNormCheck, sNormCheck, sArg); // should equal 1.000000...

    h ^= simdSlotChecksum(slotPtr(sSin));
    h *= 1099511628211;
    h ^= simdSlotChecksum(slotPtr(sCos));
    h *= 1099511628211;
    h ^= simdSlotChecksum(slotPtr(sNormCheck));
    h *= 1099511628211;
  }

  // Mix all computed 256-bit MPFR slots into final u64 digest
  const slotsToHash: StaticArray<i32> = [
    sPi, sGain, sSqrt2, sInvSqrt3, sInvSqrt7, sPhi, sAgm, sLn2, sLnPi, sExp1, sRamanujan,
  ];
  for (let i: i32 = 0; i < slotsToHash.length; i++) {
    const sl = unchecked(slotsToHash[i]);
    h ^= simdSlotChecksum(slotPtr(sl));
    h *= 1099511628211;
  }

  // Include sanity-checked integer part of exp(pi * sqrt(163)) via f64 conversion
  const ramF64 = reinterpret<u64>(mpfrToF64(sRamanujan));
  h ^= ramF64;
  h *= 1099511628211;
  return h ^ (h >> 32);
}
