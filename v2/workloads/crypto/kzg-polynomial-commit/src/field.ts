// 256-bit Montgomery field arithmetic for BN254 base field Fq and scalar field Fr.
// Each field element occupies 32 bytes (4 little-endian u64 limbs).

export const FE_BYTES: usize = 32;

// BN254 Fq modulus q = 0x30644e72e131a029b85045b68181585d97816a916871ca8d3c208c16d87cfd47
export const Q_MOD: StaticArray<u64> = [
  0x3c208c16d87cfd47,
  0x97816a916871ca8d,
  0xb85045b68181585d,
  0x30644e72e131a029
];
const Q_INV64: u64 = 0x87d20782e4866389;
export const FQ_R2: StaticArray<u64> = [
  0xf32cfc5b538afa89,
  0xb5e71911d44501fb,
  0x47ab1eff0a417ff6,
  0x06d89f71cab8351f
];
export const FQ_ONE: StaticArray<u64> = [
  0xd35d438dc58f0d9d,
  0x0a78eb28f5c70b3d,
  0x666ea36f7879462c,
  0x0e0a77c19a07df2f
];
export const FQ_TWO: StaticArray<u64> = [
  0xa6ba871b8b1e1b3a,
  0x14f1d651eb8e167b,
  0xccdd46def0f28c58,
  0x1c14ef83340fbe5e
];
export const FQ_THREE: StaticArray<u64> = [
  0x7a17caa950ad28d7,
  0x1f6ac17ae15521b9,
  0x334bea4e696bd284,
  0x2a1f6744ce179d8e
];

// BN254 Fr modulus r = 0x30644e72e131a029b85045b68181585d2833e84879b9709143e1f593f0000001
export const R_MOD: StaticArray<u64> = [
  0x43e1f593f0000001,
  0x2833e84879b97091,
  0xb85045b68181585d,
  0x30644e72e131a029
];
const R_INV64: u64 = 0xc2e1f593efffffff;
export const FR_R2: StaticArray<u64> = [
  0x1bb8e645ae216da7,
  0x53fe3ab1e35c59e3,
  0x8c49833d53bb8085,
  0x0216d0b17f4e44a5
];
export const FR_ONE: StaticArray<u64> = [
  0xac96341c4ffffffb,
  0x36fc76959f60cd29,
  0x666ea36f7879462e,
  0x0e0a77c19a07df2f
];

// Scratch buffers for arithmetic operations
const SCRATCH_T: usize = memory.data(40);
const SCRATCH_EXP: usize = memory.data(32);
const SCRATCH_BASE: usize = memory.data(32);
const SCRATCH_RES: usize = memory.data(32);
const SCRATCH_TMP: usize = memory.data(32);

let gMulHi: u64 = 0;

@inline
function mul64(a: u64, b: u64): u64 {
  const a0: u64 = a & 0xffffffff;
  const a1: u64 = a >> 32;
  const b0: u64 = b & 0xffffffff;
  const b1: u64 = b >> 32;

  const p00: u64 = a0 * b0;
  const p01: u64 = a0 * b1;
  const p10: u64 = a1 * b0;
  const p11: u64 = a1 * b1;

  const mid: u64 = (p00 >> 32) + (p01 & 0xffffffff) + (p10 & 0xffffffff);
  gMulHi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32);
  return (p00 & 0xffffffff) | (mid << 32);
}

@inline
export function feZero(dst: usize): void {
  memory.fill(dst, 0, FE_BYTES);
}

@inline
export function feCopy(dst: usize, src: usize): void {
  memory.copy(dst, src, FE_BYTES);
}

@inline
export function feLoadStatic(dst: usize, arr: StaticArray<u64>): void {
  store<u64>(dst, unchecked(arr[0]), 0);
  store<u64>(dst, unchecked(arr[1]), 8);
  store<u64>(dst, unchecked(arr[2]), 16);
  store<u64>(dst, unchecked(arr[3]), 24);
}

@inline
export function feIsZero(a: usize): bool {
  return (
    load<u64>(a, 0) | load<u64>(a, 8) | load<u64>(a, 16) | load<u64>(a, 24)
  ) == 0;
}

@inline
export function feEq(a: usize, b: usize): bool {
  return (
    load<u64>(a, 0) == load<u64>(b, 0) &&
    load<u64>(a, 8) == load<u64>(b, 8) &&
    load<u64>(a, 16) == load<u64>(b, 16) &&
    load<u64>(a, 24) == load<u64>(b, 24)
  );
}

function feGte(a: usize, modArr: StaticArray<u64>): bool {
  for (let i: i32 = 3; i >= 0; i--) {
    const av = load<u64>(a + (<usize>i << 3));
    const mv = unchecked(modArr[i]);
    if (av > mv) return true;
    if (av < mv) return false;
  }
  return true;
}

function feSubModNoCheck(dst: usize, a: usize, modArr: StaticArray<u64>): void {
  let borrow: u64 = 0;
  for (let i: i32 = 0; i < 4; i++) {
    const off: usize = <usize>i << 3;
    const av = load<u64>(a + off);
    const mv = unchecked(modArr[i]);
    const diff = av - mv;
    const b1: u64 = av < mv ? 1 : 0;
    const diff2 = diff - borrow;
    const b2: u64 = diff < borrow ? 1 : 0;
    store<u64>(dst + off, diff2);
    borrow = b1 + b2;
  }
}

export function feAddMod(dst: usize, a: usize, b: usize, modArr: StaticArray<u64>): void {
  let carry: u64 = 0;
  for (let i: i32 = 0; i < 4; i++) {
    const off: usize = <usize>i << 3;
    const av = load<u64>(a + off);
    const bv = load<u64>(b + off);
    const s1 = av + bv;
    const c1: u64 = s1 < av ? 1 : 0;
    const s2 = s1 + carry;
    const c2: u64 = s2 < s1 ? 1 : 0;
    store<u64>(dst + off, s2);
    carry = c1 + c2;
  }
  if (carry != 0 || feGte(dst, modArr)) {
    feSubModNoCheck(dst, dst, modArr);
  }
}

export function feSubMod(dst: usize, a: usize, b: usize, modArr: StaticArray<u64>): void {
  let borrow: u64 = 0;
  for (let i: i32 = 0; i < 4; i++) {
    const off: usize = <usize>i << 3;
    const av = load<u64>(a + off);
    const bv = load<u64>(b + off);
    const d1 = av - bv;
    const b1: u64 = av < bv ? 1 : 0;
    const d2 = d1 - borrow;
    const b2: u64 = d1 < borrow ? 1 : 0;
    store<u64>(dst + off, d2);
    borrow = b1 + b2;
  }
  if (borrow != 0) {
    let carry: u64 = 0;
    for (let i: i32 = 0; i < 4; i++) {
      const off: usize = <usize>i << 3;
      const dv = load<u64>(dst + off);
      const mv = unchecked(modArr[i]);
      const s1 = dv + mv;
      const c1: u64 = s1 < dv ? 1 : 0;
      const s2 = s1 + carry;
      const c2: u64 = s2 < s1 ? 1 : 0;
      store<u64>(dst + off, s2);
      carry = c1 + c2;
    }
  }
}

export function feNegMod(dst: usize, a: usize, modArr: StaticArray<u64>): void {
  if (feIsZero(a)) {
    feZero(dst);
    return;
  }
  let borrow: u64 = 0;
  for (let i: i32 = 0; i < 4; i++) {
    const off: usize = <usize>i << 3;
    const mv = unchecked(modArr[i]);
    const av = load<u64>(a + off);
    const d1 = mv - av;
    const b1: u64 = mv < av ? 1 : 0;
    const d2 = d1 - borrow;
    const b2: u64 = d1 < borrow ? 1 : 0;
    store<u64>(dst + off, d2);
    borrow = b1 + b2;
  }
}

// CIOS Montgomery multiplication: dst = (a * b * R^-1) mod p
export function feMulMont(
  dst: usize,
  a: usize,
  b: usize,
  modArr: StaticArray<u64>,
  inv64: u64
): void {
  let t0: u64 = 0;
  let t1: u64 = 0;
  let t2: u64 = 0;
  let t3: u64 = 0;
  let t4: u64 = 0;

  const a0 = load<u64>(a, 0);
  const a1 = load<u64>(a, 8);
  const a2 = load<u64>(a, 16);
  const a3 = load<u64>(a, 24);

  const p0 = unchecked(modArr[0]);
  const p1 = unchecked(modArr[1]);
  const p2 = unchecked(modArr[2]);
  const p3 = unchecked(modArr[3]);

  for (let i: i32 = 0; i < 4; i++) {
    const bi = load<u64>(b + (<usize>i << 3));

    // Multiply-accumulate t += a * bi
    let c: u64 = 0;
    let lo = mul64(a0, bi);
    let hi = gMulHi;
    let s = t0 + lo;
    let c1: u64 = s < t0 ? 1 : 0;
    t0 = s;
    c = hi + c1;

    lo = mul64(a1, bi);
    hi = gMulHi;
    s = t1 + lo;
    c1 = s < t1 ? 1 : 0;
    let s2 = s + c;
    let c2: u64 = s2 < s ? 1 : 0;
    t1 = s2;
    c = hi + c1 + c2;

    lo = mul64(a2, bi);
    hi = gMulHi;
    s = t2 + lo;
    c1 = s < t2 ? 1 : 0;
    s2 = s + c;
    c2 = s2 < s ? 1 : 0;
    t2 = s2;
    c = hi + c1 + c2;

    lo = mul64(a3, bi);
    hi = gMulHi;
    s = t3 + lo;
    c1 = s < t3 ? 1 : 0;
    s2 = s + c;
    c2 = s2 < s ? 1 : 0;
    t3 = s2;
    t4 = hi + c1 + c2;

    // Montgomery reduction step
    const m: u64 = t0 * inv64;
    lo = mul64(p0, m);
    hi = gMulHi;
    s = t0 + lo;
    c1 = s < t0 ? 1 : 0;
    c = hi + c1;

    lo = mul64(p1, m);
    hi = gMulHi;
    s = t1 + lo;
    c1 = s < t1 ? 1 : 0;
    s2 = s + c;
    c2 = s2 < s ? 1 : 0;
    t0 = s2;
    c = hi + c1 + c2;

    lo = mul64(p2, m);
    hi = gMulHi;
    s = t2 + lo;
    c1 = s < t2 ? 1 : 0;
    s2 = s + c;
    c2 = s2 < s ? 1 : 0;
    t1 = s2;
    c = hi + c1 + c2;

    lo = mul64(p3, m);
    hi = gMulHi;
    s = t3 + lo;
    c1 = s < t3 ? 1 : 0;
    s2 = s + c;
    c2 = s2 < s ? 1 : 0;
    t2 = s2;
    t3 = t4 + hi + c1 + c2;
  }

  store<u64>(dst, t0, 0);
  store<u64>(dst, t1, 8);
  store<u64>(dst, t2, 16);
  store<u64>(dst, t3, 24);

  if (feGte(dst, modArr)) {
    feSubModNoCheck(dst, dst, modArr);
  }
}

// --- Fq convenience wrappers ---
@inline export function fqAdd(d: usize, a: usize, b: usize): void { feAddMod(d, a, b, Q_MOD); }
@inline export function fqSub(d: usize, a: usize, b: usize): void { feSubMod(d, a, b, Q_MOD); }
@inline export function fqNeg(d: usize, a: usize): void { feNegMod(d, a, Q_MOD); }
@inline export function fqMul(d: usize, a: usize, b: usize): void { feMulMont(d, a, b, Q_MOD, Q_INV64); }
@inline export function fqSqr(d: usize, a: usize): void { feMulMont(d, a, a, Q_MOD, Q_INV64); }
@inline export function fqDouble(d: usize, a: usize): void { feAddMod(d, a, a, Q_MOD); }

export function fqToMont(dst: usize, src: usize): void {
  feLoadStatic(SCRATCH_TMP, FQ_R2);
  fqMul(dst, src, SCRATCH_TMP);
}

export function fqFromMont(dst: usize, src: usize): void {
  feZero(SCRATCH_TMP);
  store<u64>(SCRATCH_TMP, 1, 0);
  fqMul(dst, src, SCRATCH_TMP);
}

export function fqInv(dst: usize, a: usize): void {
  if (feIsZero(a)) {
    feZero(dst);
    return;
  }
  // exp = q - 2
  feLoadStatic(SCRATCH_EXP, Q_MOD);
  store<u64>(SCRATCH_EXP, load<u64>(SCRATCH_EXP, 0) - 2, 0);
  feCopy(SCRATCH_BASE, a);
  feLoadStatic(SCRATCH_RES, FQ_ONE);
  for (let i: i32 = 0; i < 4; i++) {
    let w = load<u64>(SCRATCH_EXP + (<usize>i << 3));
    for (let bit: i32 = 0; bit < 64; bit++) {
      if ((w & 1) != 0) {
        fqMul(SCRATCH_RES, SCRATCH_RES, SCRATCH_BASE);
      }
      fqSqr(SCRATCH_BASE, SCRATCH_BASE);
      w >>= 1;
    }
  }
  feCopy(dst, SCRATCH_RES);
}

// --- Fr convenience wrappers ---
@inline export function frAdd(d: usize, a: usize, b: usize): void { feAddMod(d, a, b, R_MOD); }
@inline export function frSub(d: usize, a: usize, b: usize): void { feSubMod(d, a, b, R_MOD); }
@inline export function frNeg(d: usize, a: usize): void { feNegMod(d, a, R_MOD); }
@inline export function frMul(d: usize, a: usize, b: usize): void { feMulMont(d, a, b, R_MOD, R_INV64); }
@inline export function frSqr(d: usize, a: usize): void { feMulMont(d, a, a, R_MOD, R_INV64); }

export function frToMont(dst: usize, src: usize): void {
  feLoadStatic(SCRATCH_TMP, FR_R2);
  frMul(dst, src, SCRATCH_TMP);
}

export function frFromMont(dst: usize, src: usize): void {
  feZero(SCRATCH_TMP);
  store<u64>(SCRATCH_TMP, 1, 0);
  frMul(dst, src, SCRATCH_TMP);
}

export function frInv(dst: usize, a: usize): void {
  if (feIsZero(a)) {
    feZero(dst);
    return;
  }
  // exp = r - 2
  feLoadStatic(SCRATCH_EXP, R_MOD);
  // R_MOD[0] ends in ...0001, so r - 2 borrows from limb 0 -> ...fffffffe with borrow?
  // Wait: 0x43e1f593f0000001 - 2 = 0x43e1f593efffffff!
  store<u64>(SCRATCH_EXP, 0x43e1f593efffffff, 0);
  feCopy(SCRATCH_BASE, a);
  feLoadStatic(SCRATCH_RES, FR_ONE);
  for (let i: i32 = 0; i < 4; i++) {
    let w = load<u64>(SCRATCH_EXP + (<usize>i << 3));
    for (let bit: i32 = 0; bit < 64; bit++) {
      if ((w & 1) != 0) {
        frMul(SCRATCH_RES, SCRATCH_RES, SCRATCH_BASE);
      }
      frSqr(SCRATCH_BASE, SCRATCH_BASE);
      w >>= 1;
    }
  }
  feCopy(dst, SCRATCH_RES);
}
