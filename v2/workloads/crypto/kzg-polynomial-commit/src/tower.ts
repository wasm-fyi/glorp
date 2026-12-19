// BN254 extension field tower: Fq2 = Fq[u]/(u^2+1), Fq6 = Fq2[v]/(v^3-(9+u)), Fq12 = Fq6[w]/(w^2-v).
import {
  FE_BYTES, FQ_ONE, feZero, feCopy, feLoadStatic, feEq, feIsZero,
  fqAdd, fqSub, fqNeg, fqMul, fqSqr, fqDouble, fqInv
} from "./field";

export const FQ2_BYTES: usize = 64;
export const FQ6_BYTES: usize = 192;
export const FQ12_BYTES: usize = 384;

// Frobenius constants in Montgomery form
const GAMMA11_0: StaticArray<u64> = [0xaf9ba69633144907, 0xca6b1d7387afb78a, 0x11bded5ef08a2087, 0x02f34d751a1f3a7c];
const GAMMA11_1: StaticArray<u64> = [0xa222ae234c492d72, 0xd00f02a4565de15b, 0xdc2ff3a253dfc926, 0x10a75716b3899551];
const GAMMA12_0: StaticArray<u64> = [0xb5773b104563ab30, 0x347f91c8a9aa6454, 0x7a007127242e0991, 0x1956bcd8118214ec];
const GAMMA12_1: StaticArray<u64> = [0x6e849f1ea0aa4757, 0xaa1c7b6d89f89141, 0xb6e713cdfae0ca3a, 0x26694fbb4e82ebc3];
const GAMMA13_0: StaticArray<u64> = [0xe4bbdd0c2936b629, 0xbb30f162e133bacb, 0x31a9d1b6f9645366, 0x253570bea500f8dd];
const GAMMA13_1: StaticArray<u64> = [0xa1d77ce45ffe77c7, 0x07affd117826d1db, 0x6d16bd27bb7edc6b, 0x2c87200285defecc];
const GAMMA14_0: StaticArray<u64> = [0x7361d77f843abe92, 0xa5bb2bd3273411fb, 0x9c941f314b3e2399, 0x15df9cddbb9fd3ec];
const GAMMA14_1: StaticArray<u64> = [0x5dddfd154bd8c949, 0x62cb29a5a4445b60, 0x37bc870a0c7dd2b9, 0x24830a9d3171f0fd];
const GAMMA15_0: StaticArray<u64> = [0xc970692f41690fe7, 0xe240342127694b0b, 0x32bee66b83c459e8, 0x12aabced0ab08841];
const GAMMA15_1: StaticArray<u64> = [0x0d485d2340aebfa9, 0x05193418ab2fcc57, 0xd3b0a40b8a4910f5, 0x2f21ebb535d2925a];

const GAMMA21: StaticArray<u64> = [0xca8d800500fa1bf2, 0xf0c5d61468b39769, 0x0e201271ad0d4418, 0x04290f65bad856e6];
const GAMMA22: StaticArray<u64> = [0x3350c88e13e80b9c, 0x7dce557cdb5e56b9, 0x6001b4b8b615564a, 0x2682e617020217e0];
const GAMMA23: StaticArray<u64> = [0x68c3488912edefaa, 0x8d087f6872aabf4f, 0x51e1a24709081231, 0x2259d6b14729c0fa];
const GAMMA24: StaticArray<u64> = [0x71930c11d782e155, 0xa6bb947cffbe3323, 0xaa303344d4741444, 0x2c3b3f0d26594943];
const GAMMA25: StaticArray<u64> = [0x08cfc388c494f1ab, 0x19b315148d1373d4, 0x584e90fdcb6c0213, 0x09e1685bdf2f8849];

const GAMMA31_0: StaticArray<u64> = [0x365316184e46d97d, 0x0af7129ed4c96d9f, 0x659da72fca1009b5, 0x08116d8983a20d23];
const GAMMA31_1: StaticArray<u64> = [0xb1df4af7c39c1939, 0x3d9f02878a73bf7f, 0x9b2220928caf0ae0, 0x26684515eff054a6];
const GAMMA32_0: StaticArray<u64> = [0xc9af22f716ad6bad, 0xb311782a4aa662b2, 0x19eeaf64e248c7f4, 0x20273e77e3439f82];
const GAMMA32_1: StaticArray<u64> = [0xacc02860f7ce93ac, 0x3933d5817ba76b4c, 0x69e6188b446c8467, 0x0a46036d4417cc55];
const GAMMA33_0: StaticArray<u64> = [0x5764af0aaf46471e, 0xdc50792e873e0fc1, 0x86a673ff881d04f6, 0x0b2eddb43c30a74c];
const GAMMA33_1: StaticArray<u64> = [0x9a490f32787e8580, 0x8fd16d7ff04af8b1, 0x4b39888ec6027bf2, 0x03dd2e705b52a15d];
const GAMMA34_0: StaticArray<u64> = [0x448a93a57b6762df, 0xbfd62df528fdeadf, 0xd858f5d00e9bd47a, 0x06b03d4d3476ec58];
const GAMMA34_1: StaticArray<u64> = [0x2b19daf4bcc936d1, 0xa1a54e7a56f4299f, 0xb533eee05adeaef1, 0x170c812b84dda0b2];
const GAMMA35_0: StaticArray<u64> = [0xe0bc4b2275cf559f, 0xc238b945c154e60f, 0x803982a5929a7d5e, 0x15ce052df7e4a37e];
const GAMMA35_1: StaticArray<u64> = [0x2d28efbdbf3799a7, 0x9b097e3c1ad60773, 0x982d4113af4a535b, 0x24e18991e3056063];

// Dedicated static scratch pools per tower layer
const T2: usize = memory.data(256);
const T6: usize = memory.data(1280);
const T12: usize = memory.data(2304);
const T_GAMMA: usize = memory.data(64);

// ---- Fq2 ----
@inline export function fq2Zero(d: usize): void { memory.fill(d, 0, FQ2_BYTES); }
@inline export function fq2Copy(d: usize, s: usize): void { memory.copy(d, s, FQ2_BYTES); }
@inline export function fq2IsZero(a: usize): bool { return feIsZero(a) && feIsZero(a + FE_BYTES); }
@inline export function fq2Eq(a: usize, b: usize): bool { return feEq(a, b) && feEq(a + FE_BYTES, b + FE_BYTES); }

export function fq2Add(d: usize, a: usize, b: usize): void {
  fqAdd(d, a, b);
  fqAdd(d + FE_BYTES, a + FE_BYTES, b + FE_BYTES);
}

export function fq2Sub(d: usize, a: usize, b: usize): void {
  fqSub(d, a, b);
  fqSub(d + FE_BYTES, a + FE_BYTES, b + FE_BYTES);
}

export function fq2Neg(d: usize, a: usize): void {
  fqNeg(d, a);
  fqNeg(d + FE_BYTES, a + FE_BYTES);
}

export function fq2Conj(d: usize, a: usize): void {
  feCopy(d, a);
  fqNeg(d + FE_BYTES, a + FE_BYTES);
}

export function fq2Double(d: usize, a: usize): void {
  fqDouble(d, a);
  fqDouble(d + FE_BYTES, a + FE_BYTES);
}

export function fq2MulScalar(d: usize, a: usize, s: usize): void {
  fqMul(d, a, s);
  fqMul(d + FE_BYTES, a + FE_BYTES, s);
}

export function fq2Mul(d: usize, a: usize, b: usize): void {
  const t0 = T2;
  const t1 = T2 + 32;
  const t2 = T2 + 64;
  fqMul(t0, a, b);
  fqMul(t1, a + FE_BYTES, b + FE_BYTES);
  fqAdd(t2, a, a + FE_BYTES);
  const t3 = T2 + 96;
  fqAdd(t3, b, b + FE_BYTES);
  fqMul(t2, t2, t3);
  fqSub(t2, t2, t0);
  fqSub(d + FE_BYTES, t2, t1);
  fqSub(d, t0, t1);
}

export function fq2Sqr(d: usize, a: usize): void {
  const t0 = T2;
  const t1 = T2 + 32;
  const t2 = T2 + 64;
  fqAdd(t0, a, a + FE_BYTES);
  fqSub(t1, a, a + FE_BYTES);
  fqMul(t2, a, a + FE_BYTES);
  fqMul(d, t0, t1);
  fqDouble(d + FE_BYTES, t2);
}

// Multiply by xi = 9 + u: (a0 + a1*u)(9 + u) = (9*a0 - a1) + (a0 + 9*a1)*u
export function fq2MulXi(d: usize, a: usize): void {
  const t0 = T2;
  const t1 = T2 + 32;
  // 9*x = 8*x + x
  fqDouble(t0, a); fqDouble(t0, t0); fqDouble(t0, t0); fqAdd(t0, t0, a); // 9*a0
  fqDouble(t1, a + FE_BYTES); fqDouble(t1, t1); fqDouble(t1, t1); fqAdd(t1, t1, a + FE_BYTES); // 9*a1
  const out0 = T2 + 64;
  fqSub(out0, t0, a + FE_BYTES);
  fqAdd(d + FE_BYTES, a, t1);
  feCopy(d, out0);
}

export function fq2Inv(d: usize, a: usize): void {
  const t0 = T2 + 128;
  const t1 = T2 + 160;
  fqSqr(t0, a);
  fqSqr(t1, a + FE_BYTES);
  fqAdd(t0, t0, t1);
  fqInv(t1, t0);
  fqMul(d, a, t1);
  fqNeg(t0, a + FE_BYTES);
  fqMul(d + FE_BYTES, t0, t1);
}

// ---- Fq6 ----
@inline export function fq6Zero(d: usize): void { memory.fill(d, 0, FQ6_BYTES); }
@inline export function fq6Copy(d: usize, s: usize): void { memory.copy(d, s, FQ6_BYTES); }

export function fq6Add(d: usize, a: usize, b: usize): void {
  fq2Add(d, a, b);
  fq2Add(d + 64, a + 64, b + 64);
  fq2Add(d + 128, a + 128, b + 128);
}

export function fq6Sub(d: usize, a: usize, b: usize): void {
  fq2Sub(d, a, b);
  fq2Sub(d + 64, a + 64, b + 64);
  fq2Sub(d + 128, a + 128, b + 128);
}

export function fq6Neg(d: usize, a: usize): void {
  fq2Neg(d, a);
  fq2Neg(d + 64, a + 64);
  fq2Neg(d + 128, a + 128);
}

// Multiply by v in Fq6: (c0, c1, c2)*v = (c2*xi, c0, c1)
export function fq6MulV(d: usize, a: usize): void {
  const c2xi = T6;
  fq2MulXi(c2xi, a + 128);
  fq2Copy(d + 128, a + 64);
  fq2Copy(d + 64, a);
  fq2Copy(d, c2xi);
}

export function fq6Mul(d: usize, a: usize, b: usize): void {
  const v0 = T6;          // 64
  const v1 = T6 + 64;     // 64
  const v2 = T6 + 128;    // 64
  const t0 = T6 + 192;    // 64
  const t1 = T6 + 256;    // 64
  const c0 = T6 + 320;    // 64
  const c1 = T6 + 384;    // 64
  const c2 = T6 + 448;    // 64

  fq2Mul(v0, a, b);
  fq2Mul(v1, a + 64, b + 64);
  fq2Mul(v2, a + 128, b + 128);

  // c0 = v0 + xi * ((a1+a2)*(b1+b2) - (v1+v2))
  fq2Add(t0, a + 64, a + 128);
  fq2Add(t1, b + 64, b + 128);
  fq2Mul(t0, t0, t1);
  fq2Add(t1, v1, v2);
  fq2Sub(t0, t0, t1);
  fq2MulXi(t0, t0);
  fq2Add(c0, v0, t0);

  // c1 = ((a0+a1)*(b0+b1) - (v0+v1)) + xi*v2
  fq2Add(t0, a, a + 64);
  fq2Add(t1, b, b + 64);
  fq2Mul(t0, t0, t1);
  fq2Add(t1, v0, v1);
  fq2Sub(t0, t0, t1);
  fq2MulXi(t1, v2);
  fq2Add(c1, t0, t1);

  // c2 = ((a0+a2)*(b0+b2) - (v0+v2)) + v1
  fq2Add(t0, a, a + 128);
  fq2Add(t1, b, b + 128);
  fq2Mul(t0, t0, t1);
  fq2Add(t1, v0, v2);
  fq2Sub(t0, t0, t1);
  fq2Add(c2, t0, v1);

  fq2Copy(d, c0);
  fq2Copy(d + 64, c1);
  fq2Copy(d + 128, c2);
}

export function fq6Inv(d: usize, a: usize): void {
  const t0 = T6 + 512;
  const t1 = T6 + 576;
  const t2 = T6 + 640;
  const u0 = T6 + 704;
  const u1 = T6 + 768;
  const denom = T6 + 832;

  // t0 = a0^2 - xi*a1*a2
  fq2Sqr(t0, a);
  fq2Mul(u0, a + 64, a + 128);
  fq2MulXi(u0, u0);
  fq2Sub(t0, t0, u0);

  // t1 = xi*a2^2 - a0*a1
  fq2Sqr(t1, a + 128);
  fq2MulXi(t1, t1);
  fq2Mul(u0, a, a + 64);
  fq2Sub(t1, t1, u0);

  // t2 = a1^2 - a0*a2
  fq2Sqr(t2, a + 64);
  fq2Mul(u0, a, a + 128);
  fq2Sub(t2, t2, u0);

  // denom = a0*t0 + xi*(a2*t1 + a1*t2)
  fq2Mul(denom, a, t0);
  fq2Mul(u0, a + 128, t1);
  fq2Mul(u1, a + 64, t2);
  fq2Add(u0, u0, u1);
  fq2MulXi(u0, u0);
  fq2Add(denom, denom, u0);

  fq2Inv(u0, denom);
  fq2Mul(d, t0, u0);
  fq2Mul(d + 64, t1, u0);
  fq2Mul(d + 128, t2, u0);
}

// ---- Fq12 ----
@inline export function fq12Zero(d: usize): void { memory.fill(d, 0, FQ12_BYTES); }
@inline export function fq12Copy(d: usize, s: usize): void { memory.copy(d, s, FQ12_BYTES); }

export function fq12One(d: usize): void {
  fq12Zero(d);
  feLoadStatic(d, FQ_ONE);
}

export function fq12IsOne(a: usize): bool {
  const one = T12;
  fq12One(one);
  for (let i: usize = 0; i < FQ12_BYTES; i += 8) {
    if (load<u64>(a + i) != load<u64>(one + i)) return false;
  }
  return true;
}

export function fq12Eq(a: usize, b: usize): bool {
  for (let i: usize = 0; i < FQ12_BYTES; i += 8) {
    if (load<u64>(a + i) != load<u64>(b + i)) return false;
  }
  return true;
}

export function fq12Conj(d: usize, a: usize): void {
  fq6Copy(d, a);
  fq6Neg(d + FQ6_BYTES, a + FQ6_BYTES);
}

export function fq12Mul(d: usize, a: usize, b: usize): void {
  const v0 = T12;          // 192
  const v1 = T12 + 192;    // 192
  const t0 = T12 + 384;    // 192
  const t1 = T12 + 576;    // 192
  const c0 = T12 + 768;    // 192

  fq6Mul(v0, a, b);
  fq6Mul(v1, a + FQ6_BYTES, b + FQ6_BYTES);

  fq6MulV(t0, v1);
  fq6Add(c0, v0, t0);

  fq6Add(t0, a, a + FQ6_BYTES);
  fq6Add(t1, b, b + FQ6_BYTES);
  fq6Mul(t0, t0, t1);
  fq6Add(t1, v0, v1);
  fq6Sub(d + FQ6_BYTES, t0, t1);
  fq6Copy(d, c0);
}

export function fq12Sqr(d: usize, a: usize): void {
  const ab = T12;          // 192
  const t0 = T12 + 192;    // 192
  const t1 = T12 + 384;    // 192
  const c0 = T12 + 576;    // 192

  fq6Mul(ab, a, a + FQ6_BYTES);
  fq6Add(t0, a, a + FQ6_BYTES);
  fq6MulV(t1, a + FQ6_BYTES);
  fq6Add(t1, a, t1);
  fq6Mul(t0, t0, t1);
  fq6MulV(t1, ab);
  fq6Add(t1, t1, ab);
  fq6Sub(c0, t0, t1);
  fq6Add(d + FQ6_BYTES, ab, ab);
  fq6Copy(d, c0);
}

export function fq12Inv(d: usize, a: usize): void {
  const t0 = T12 + 960;
  const t1 = T12 + 1152;
  const invt = T12 + 1344;

  fq6Mul(t0, a, a);
  fq6Mul(t1, a + FQ6_BYTES, a + FQ6_BYTES);
  fq6MulV(t1, t1);
  fq6Sub(t0, t0, t1);
  fq6Inv(invt, t0);
  fq6Mul(d, a, invt);
  fq6Mul(d + FQ6_BYTES, a + FQ6_BYTES, invt);
  fq6Neg(d + FQ6_BYTES, d + FQ6_BYTES);
}

@inline
function loadGamma2(lo: StaticArray<u64>, hi: StaticArray<u64>): usize {
  feLoadStatic(T_GAMMA, lo);
  feLoadStatic(T_GAMMA + 32, hi);
  return T_GAMMA;
}

export function fq12Frob1(d: usize, a: usize): void {
  const tmp = T12 + 1536;
  fq12Copy(tmp, a);
  fq2Conj(d, tmp);
  fq2Conj(d + 64, tmp + 64);
  fq2Mul(d + 64, d + 64, loadGamma2(GAMMA12_0, GAMMA12_1));
  fq2Conj(d + 128, tmp + 128);
  fq2Mul(d + 128, d + 128, loadGamma2(GAMMA14_0, GAMMA14_1));

  fq2Conj(d + 192, tmp + 192);
  fq2Mul(d + 192, d + 192, loadGamma2(GAMMA11_0, GAMMA11_1));
  fq2Conj(d + 256, tmp + 256);
  fq2Mul(d + 256, d + 256, loadGamma2(GAMMA13_0, GAMMA13_1));
  fq2Conj(d + 320, tmp + 320);
  fq2Mul(d + 320, d + 320, loadGamma2(GAMMA15_0, GAMMA15_1));
}

export function fq12Frob2(d: usize, a: usize): void {
  const tmp = T12 + 1536;
  fq12Copy(tmp, a);
  fq2Copy(d, tmp);
  feLoadStatic(T_GAMMA, GAMMA22);
  fq2MulScalar(d + 64, tmp + 64, T_GAMMA);
  feLoadStatic(T_GAMMA, GAMMA24);
  fq2MulScalar(d + 128, tmp + 128, T_GAMMA);
  feLoadStatic(T_GAMMA, GAMMA21);
  fq2MulScalar(d + 192, tmp + 192, T_GAMMA);
  feLoadStatic(T_GAMMA, GAMMA23);
  fq2MulScalar(d + 256, tmp + 256, T_GAMMA);
  feLoadStatic(T_GAMMA, GAMMA25);
  fq2MulScalar(d + 320, tmp + 320, T_GAMMA);
}

export function fq12Frob3(d: usize, a: usize): void {
  const tmp = T12 + 1536;
  fq12Copy(tmp, a);
  fq2Conj(d, tmp);
  fq2Conj(d + 64, tmp + 64);
  fq2Mul(d + 64, d + 64, loadGamma2(GAMMA32_0, GAMMA32_1));
  fq2Conj(d + 128, tmp + 128);
  fq2Mul(d + 128, d + 128, loadGamma2(GAMMA34_0, GAMMA34_1));

  fq2Conj(d + 192, tmp + 192);
  fq2Mul(d + 192, d + 192, loadGamma2(GAMMA31_0, GAMMA31_1));
  fq2Conj(d + 256, tmp + 256);
  fq2Mul(d + 256, d + 256, loadGamma2(GAMMA33_0, GAMMA33_1));
  fq2Conj(d + 320, tmp + 320);
  fq2Mul(d + 320, d + 320, loadGamma2(GAMMA35_0, GAMMA35_1));
}

// Compute d = a^x where BN254 parameter x = 4965661367192848881 = 0x44e992b44a6909f1
export function fq12PowX(d: usize, a: usize): void {
  const res = T12 + 1920;
  fq12One(res);
  let e: u64 = 0x44e992b44a6909f1;
  // Square-and-multiply MSB-first from bit 62 down to 0
  for (let bit: i32 = 62; bit >= 0; bit--) {
    fq12Sqr(res, res);
    if (((e >> <u64>bit) & 1) != 0) {
      fq12Mul(res, res, a);
    }
  }
  fq12Copy(d, res);
}

// G2 Frobenius helpers using GAMMA12, GAMMA13, GAMMA22, GAMMA23
export function g2Frob1Coords(dx: usize, dy: usize, qx: usize, qy: usize): void {
  fq2Conj(dx, qx);
  fq2Mul(dx, dx, loadGamma2(GAMMA12_0, GAMMA12_1));
  fq2Conj(dy, qy);
  fq2Mul(dy, dy, loadGamma2(GAMMA13_0, GAMMA13_1));
}

export function g2Frob2Coords(dx: usize, dy: usize, qx: usize, qy: usize): void {
  feLoadStatic(T_GAMMA, GAMMA22);
  fq2MulScalar(dx, qx, T_GAMMA);
  feLoadStatic(T_GAMMA, GAMMA23);
  fq2MulScalar(dy, qy, T_GAMMA);
}
