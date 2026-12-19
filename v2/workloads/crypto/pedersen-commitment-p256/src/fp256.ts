// P-256 field (p) and scalar order (n) arithmetic using 8x32-bit little-endian limbs in linear memory.

// P-256 prime p = 2^256 - 2^224 + 2^192 + 2^96 - 1
export const P_PTR: usize = memory.data<u32>([
  0xffffffff, 0xffffffff, 0xffffffff, 0x00000000,
  0x00000000, 0x00000000, 0x00000001, 0xffffffff,
]);

// P-256 curve order n
export const N_PTR: usize = memory.data<u32>([
  0xfc632551, 0xf3b9cac2, 0xa7179e84, 0xbce6faad,
  0xffffffff, 0xffffffff, 0x00000000, 0xffffffff,
]);

// P-256 curve parameter b
export const B_PTR: usize = memory.data<u32>([
  0x27d2604b, 0x3bce3c3e, 0xcc53b0f6, 0x651d06b0,
  0x769886bc, 0xb3ebbd55, 0xaa3a93e7, 0x5ac635d8,
]);

// Generator Gx, Gy
export const GX_PTR: usize = memory.data<u32>([
  0xd898c296, 0xf4a13945, 0x2deb33a0, 0x77037d81,
  0x63a440f2, 0xf8bce6e5, 0xe12c4247, 0x6b17d1f2,
]);

export const GY_PTR: usize = memory.data<u32>([
  0x37bf51f5, 0xcbb64068, 0x6b315ece, 0x2bce3357,
  0x7c0f9e16, 0x8ee7eb4a, 0xfe1a7f9b, 0x4fe342e2,
]);

// Scratch buffers for intermediate 512-bit products and field ops
const PROD_PTR: usize = memory.data(64);
const TMP_A: usize = memory.data(32);
const TMP_B: usize = memory.data(32);
const TMP_C: usize = memory.data(32);
const EXP_BASE: usize = memory.data(32);
const EXP_ACC: usize = memory.data(32);

@inline
export function feCopy(dst: usize, src: usize): void {
  v128.store(dst, v128.load(src));
  v128.store(dst + 16, v128.load(src + 16));
}

@inline
export function feZero(dst: usize): void {
  const z = i32x4.splat(0);
  v128.store(dst, z);
  v128.store(dst + 16, z);
}

@inline
export function feOne(dst: usize): void {
  feZero(dst);
  store<u32>(dst, 1);
}

@inline
export function feIsZero(a: usize): bool {
  const v0 = v128.load(a);
  const v1 = v128.load(a + 16);
  return !v128.any_true(v128.or(v0, v1));
}

export function feEq(a: usize, b: usize): bool {
  const d0 = v128.xor(v128.load(a), v128.load(b));
  const d1 = v128.xor(v128.load(a + 16), v128.load(b + 16));
  return !v128.any_true(v128.or(d0, d1));
}

export function cmp256(a: usize, b: usize): i32 {
  for (let i: i32 = 7; i >= 0; i--) {
    const va = load<u32>(a + (<usize>i << 2));
    const vb = load<u32>(b + (<usize>i << 2));
    if (va > vb) return 1;
    if (va < vb) return -1;
  }
  return 0;
}

export function add256(out: usize, a: usize, b: usize): u32 {
  let carry: u64 = 0;
  for (let i: usize = 0; i < 8; i++) {
    const off = i << 2;
    const sum = <u64>load<u32>(a + off) + <u64>load<u32>(b + off) + carry;
    store<u32>(out + off, <u32>sum);
    carry = sum >> 32;
  }
  return <u32>carry;
}

export function sub256(out: usize, a: usize, b: usize): u32 {
  let borrow: i64 = 0;
  for (let i: usize = 0; i < 8; i++) {
    const off = i << 2;
    const diff = <i64>load<u32>(a + off) - <i64>load<u32>(b + off) - borrow;
    if (diff < 0) {
      store<u32>(out + off, <u32>(diff + 0x100000000));
      borrow = 1;
    } else {
      store<u32>(out + off, <u32>diff);
      borrow = 0;
    }
  }
  return <u32>borrow;
}

export function fpAdd(out: usize, a: usize, b: usize): void {
  const c = add256(out, a, b);
  if (c != 0 || cmp256(out, P_PTR) >= 0) {
    sub256(out, out, P_PTR);
  }
}

export function fpSub(out: usize, a: usize, b: usize): void {
  if (sub256(out, a, b) != 0) {
    add256(out, out, P_PTR);
  }
}

export function fpNeg(out: usize, a: usize): void {
  if (feIsZero(a)) {
    feZero(out);
  } else {
    sub256(out, P_PTR, a);
  }
}

// Solinas reduction for P-256 on 16 little-endian u32 words in PROD_PTR -> out.
function fpReduce512(out: usize): void {
  const c0: i64 = <i64>load<u32>(PROD_PTR + 0);
  const c1: i64 = <i64>load<u32>(PROD_PTR + 4);
  const c2: i64 = <i64>load<u32>(PROD_PTR + 8);
  const c3: i64 = <i64>load<u32>(PROD_PTR + 12);
  const c4: i64 = <i64>load<u32>(PROD_PTR + 16);
  const c5: i64 = <i64>load<u32>(PROD_PTR + 20);
  const c6: i64 = <i64>load<u32>(PROD_PTR + 24);
  const c7: i64 = <i64>load<u32>(PROD_PTR + 28);
  const c8: i64 = <i64>load<u32>(PROD_PTR + 32);
  const c9: i64 = <i64>load<u32>(PROD_PTR + 36);
  const c10: i64 = <i64>load<u32>(PROD_PTR + 40);
  const c11: i64 = <i64>load<u32>(PROD_PTR + 44);
  const c12: i64 = <i64>load<u32>(PROD_PTR + 48);
  const c13: i64 = <i64>load<u32>(PROD_PTR + 52);
  const c14: i64 = <i64>load<u32>(PROD_PTR + 56);
  const c15: i64 = <i64>load<u32>(PROD_PTR + 60);

  // NIST FIPS 186-4: s1 + 2*s2 + 2*s3 + s4 + s5 - s6 - s7 - s8 - s9
  let d0: i64 = c0 + c8 + c9 - c11 - c12 - c13 - c14;
  let d1: i64 = c1 + c9 + c10 - c12 - c13 - c14 - c15;
  let d2: i64 = c2 + c10 + c11 - c13 - c14 - c15;
  let d3: i64 = c3 + ((c11 + c12) << 1) + c13 - c15 - c8 - c9;
  let d4: i64 = c4 + ((c12 + c13) << 1) + c14 - c9 - c10;
  let d5: i64 = c5 + ((c13 + c14) << 1) + c15 - c10 - c11;
  let d6: i64 = c6 + ((c14 + c15) << 1) + c14 + c13 - c8 - c9;
  let d7: i64 = c7 + ((c15) << 1) + c15 + c8 - c10 - c11 - c12 - c13;

  // Carry propagation across 8 limbs
  let carry: i64 = 0;
  d0 += carry; store<u32>(out + 0, <u32>(d0 & 0xffffffff)); carry = d0 >> 32;
  d1 += carry; store<u32>(out + 4, <u32>(d1 & 0xffffffff)); carry = d1 >> 32;
  d2 += carry; store<u32>(out + 8, <u32>(d2 & 0xffffffff)); carry = d2 >> 32;
  d3 += carry; store<u32>(out + 12, <u32>(d3 & 0xffffffff)); carry = d3 >> 32;
  d4 += carry; store<u32>(out + 16, <u32>(d4 & 0xffffffff)); carry = d4 >> 32;
  d5 += carry; store<u32>(out + 20, <u32>(d5 & 0xffffffff)); carry = d5 >> 32;
  d6 += carry; store<u32>(out + 24, <u32>(d6 & 0xffffffff)); carry = d6 >> 32;
  d7 += carry; store<u32>(out + 28, <u32>(d7 & 0xffffffff)); carry = d7 >> 32;

  // Exact signed folding of carry * 2^256 ≡ carry * (2^224 - 2^192 - 2^96 + 1) mod p:
  while (carry != 0) {
    const k = carry;
    let l0: i64 = <i64>load<u32>(out + 0) + k;
    let l1: i64 = <i64>load<u32>(out + 4);
    let l2: i64 = <i64>load<u32>(out + 8);
    let l3: i64 = <i64>load<u32>(out + 12) - k;
    let l4: i64 = <i64>load<u32>(out + 16);
    let l5: i64 = <i64>load<u32>(out + 20);
    let l6: i64 = <i64>load<u32>(out + 24) - k;
    let l7: i64 = <i64>load<u32>(out + 28) + k;

    store<u32>(out + 0, <u32>(l0 & 0xffffffff)); carry = l0 >> 32;
    l1 += carry; store<u32>(out + 4, <u32>(l1 & 0xffffffff)); carry = l1 >> 32;
    l2 += carry; store<u32>(out + 8, <u32>(l2 & 0xffffffff)); carry = l2 >> 32;
    l3 += carry; store<u32>(out + 12, <u32>(l3 & 0xffffffff)); carry = l3 >> 32;
    l4 += carry; store<u32>(out + 16, <u32>(l4 & 0xffffffff)); carry = l4 >> 32;
    l5 += carry; store<u32>(out + 20, <u32>(l5 & 0xffffffff)); carry = l5 >> 32;
    l6 += carry; store<u32>(out + 24, <u32>(l6 & 0xffffffff)); carry = l6 >> 32;
    l7 += carry; store<u32>(out + 28, <u32>(l7 & 0xffffffff)); carry = l7 >> 32;
  }

  while (cmp256(out, P_PTR) >= 0) {
    sub256(out, out, P_PTR);
  }
}

export function fpMul(out: usize, a: usize, b: usize): void {
  const z = i32x4.splat(0);
  v128.store(PROD_PTR + 0, z);
  v128.store(PROD_PTR + 16, z);
  v128.store(PROD_PTR + 32, z);
  v128.store(PROD_PTR + 48, z);

  for (let i: usize = 0; i < 8; i++) {
    const ai = <u64>load<u32>(a + (i << 2));
    let carry: u64 = 0;
    for (let j: usize = 0; j < 8; j++) {
      const off = (i + j) << 2;
      const cur = <u64>load<u32>(PROD_PTR + off);
      const prod = ai * <u64>load<u32>(b + (j << 2)) + cur + carry;
      store<u32>(PROD_PTR + off, <u32>prod);
      carry = prod >> 32;
    }
    store<u32>(PROD_PTR + ((i + 8) << 2), <u32>carry);
  }

  fpReduce512(out);
}

@inline
export function fpSq(out: usize, a: usize): void {
  fpMul(out, a, a);
}

// Compute a^exp mod p (exp is 256-bit little-endian at expPtr)
export function fpPow(out: usize, a: usize, expPtr: usize): void {
  feCopy(EXP_BASE, a);
  feOne(EXP_ACC);

  for (let wordIdx: usize = 0; wordIdx < 8; wordIdx++) {
    let w = load<u32>(expPtr + (wordIdx << 2));
    for (let bit: i32 = 0; bit < 32; bit++) {
      if ((w & 1) != 0) {
        fpMul(EXP_ACC, EXP_ACC, EXP_BASE);
      }
      fpSq(EXP_BASE, EXP_BASE);
      w >>= 1;
    }
  }
  feCopy(out, EXP_ACC);
}

// p - 2
const P_MINUS_2_PTR: usize = memory.data<u32>([
  0xfffffffd, 0xffffffff, 0xffffffff, 0x00000000,
  0x00000000, 0x00000000, 0x00000001, 0xffffffff,
]);

// (p + 1) / 4 for square root mod p (since p ≡ 3 mod 4)
const P_PLUS_1_DIV_4_PTR: usize = memory.data<u32>([
  0x00000000, 0x00000000, 0x40000000, 0x00000000,
  0x00000000, 0x40000000, 0xc0000000, 0x3fffffff,
]);

export function fpInv(out: usize, a: usize): void {
  fpPow(out, a, P_MINUS_2_PTR);
}

export function fpSqrt(out: usize, a: usize): bool {
  fpPow(TMP_A, a, P_PLUS_1_DIV_4_PTR);
  fpSq(TMP_B, TMP_A);
  if (!feEq(TMP_B, a)) return false;
  feCopy(out, TMP_A);
  return true;
}

// Scalar arithmetic mod n (P-256 curve order)
export function scReduce(out: usize, a: usize): void {
  feCopy(out, a);
  while (cmp256(out, N_PTR) >= 0) {
    sub256(out, out, N_PTR);
  }
}

export function scAdd(out: usize, a: usize, b: usize): void {
  const c = add256(out, a, b);
  if (c != 0 || cmp256(out, N_PTR) >= 0) {
    sub256(out, out, N_PTR);
  }
}

export function scSub(out: usize, a: usize, b: usize): void {
  if (sub256(out, a, b) != 0) {
    add256(out, out, N_PTR);
  }
}

// Scalar multiply mod n using double-and-add (clean, compact, exact)
export function scMul(out: usize, a: usize, b: usize): void {
  feZero(TMP_C);
  feCopy(TMP_A, a);
  scReduce(TMP_A, TMP_A);

  for (let i: i32 = 7; i >= 0; i--) {
    const w = load<u32>(b + (<usize>i << 2));
    for (let bit: i32 = 31; bit >= 0; bit--) {
      scAdd(TMP_C, TMP_C, TMP_C);
      if (((w >> bit) & 1) != 0) {
        scAdd(TMP_C, TMP_C, TMP_A);
      }
    }
  }
  feCopy(out, TMP_C);
}
