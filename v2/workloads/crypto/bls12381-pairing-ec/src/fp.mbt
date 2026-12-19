// BLS12-381 Base Prime Field Fp (381-bit modulus) in 6-limb 64-bit Montgomery form.
// p = 0x1a0111ea397fe69a4b1ba7b6434bacd764774b84f38512bf6730d2a0f6b0f6241eabfffeb153ffffb9feffffffffaaab
// R = 2^384, INV_P = -p^{-1} mod 2^64 = 0x89f3fffcfffcfffd

const INV_P : UInt64 = 0x89f3fffcfffcfffdUL

let fp_modulus : FixedArray[UInt64] = [
  0xb9feffffffffaaabUL, 0x1eabfffeb153ffffUL, 0x6730d2a0f6b0f624UL,
  0x64774b84f38512bfUL, 0x4b1ba7b6434bacd7UL, 0x1a0111ea397fe69aUL,
]

let fp_one_limbs : FixedArray[UInt64] = [
  0x760900000002fffdUL, 0xebf4000bc40c0002UL, 0x5f48985753c758baUL,
  0x77ce585370525745UL, 0x5c071a97a256ec6dUL, 0x15f65ec3fa80e493UL,
]

let fp_four_limbs : FixedArray[UInt64] = [
  0xaa270000000cfff3UL, 0x53cc0032fc34000aUL, 0x478fe97a6b0a807fUL,
  0xb1d37ebee6ba24d7UL, 0x8ec9733bbf78ab2fUL, 0x09d645513d83de7eUL,
]

// p - 2 for Fermat inversion a^{p-2} mod p
let fp_p_minus_2 : FixedArray[UInt64] = [
  0xb9feffffffffaaa9UL, 0x1eabfffeb153ffffUL, 0x6730d2a0f6b0f624UL,
  0x64774b84f38512bfUL, 0x4b1ba7b6434bacd7UL, 0x1a0111ea397fe69aUL,
]

priv struct Fp {
  l0 : UInt64
  l1 : UInt64
  l2 : UInt64
  l3 : UInt64
  l4 : UInt64
  l5 : UInt64
}

fn Fp::zero() -> Fp {
  { l0: 0UL, l1: 0UL, l2: 0UL, l3: 0UL, l4: 0UL, l5: 0UL }
}

fn Fp::one() -> Fp {
  Fp::from_limbs(fp_one_limbs)
}

fn Fp::four() -> Fp {
  Fp::from_limbs(fp_four_limbs)
}

fn Fp::from_limbs(a : FixedArray[UInt64]) -> Fp {
  { l0: a[0], l1: a[1], l2: a[2], l3: a[3], l4: a[4], l5: a[5] }
}

fn Fp::is_zero(self : Fp) -> Bool {
  (self.l0 | self.l1 | self.l2 | self.l3 | self.l4 | self.l5) == 0UL
}

fn Fp::eq(self : Fp, other : Fp) -> Bool {
  self.l0 == other.l0 &&
  self.l1 == other.l1 &&
  self.l2 == other.l2 &&
  self.l3 == other.l3 &&
  self.l4 == other.l4 &&
  self.l5 == other.l5
}

// Multi-value helpers for 64-bit carry arithmetic
fn adc(a : UInt64, b : UInt64, carry : UInt64) -> (UInt64, UInt64) {
  let s1 = a + b
  let c1 = if s1 < a { 1UL } else { 0UL }
  let s2 = s1 + carry
  let c2 = if s2 < s1 { 1UL } else { 0UL }
  (s2, c1 + c2)
}

fn sbb(a : UInt64, b : UInt64, borrow : UInt64) -> (UInt64, UInt64) {
  let d1 = a - b
  let b1 = if a < b { 1UL } else { 0UL }
  let d2 = d1 - borrow
  let b2 = if d1 < borrow { 1UL } else { 0UL }
  (d2, b1 + b2)
}

/// Computes a + b * c + carry as (lo, hi) using 32-bit partial products.
/// Returns a 2-tuple (Wasm 2.0 multi-value return).
fn mac(a : UInt64, b : UInt64, c : UInt64, carry : UInt64) -> (UInt64, UInt64) {
  let mask32 = 0xFFFFFFFFUL
  let b_lo = b & mask32
  let b_hi = b >> 32
  let c_lo = c & mask32
  let c_hi = c >> 32

  let p0 = b_lo * c_lo
  let p1 = b_lo * c_hi
  let p2 = b_hi * c_lo
  let p3 = b_hi * c_hi

  let mid = (p0 >> 32) + (p1 & mask32) + (p2 & mask32)
  let prod_lo = (p0 & mask32) | (mid << 32)
  let prod_hi = p3 + (p1 >> 32) + (p2 >> 32) + (mid >> 32)

  let s1 = prod_lo + a
  let c1 = if s1 < prod_lo { 1UL } else { 0UL }
  let s2 = s1 + carry
  let c2 = if s2 < s1 { 1UL } else { 0UL }
  (s2, prod_hi + c1 + c2)
}

/// Conditional subtraction of p if self >= p (constant-time style).
fn fp_sub_modulus_if_ge(
  r0 : UInt64, r1 : UInt64, r2 : UInt64, r3 : UInt64, r4 : UInt64, r5 : UInt64
) -> Fp {
  let (d0, b0) = sbb(r0, fp_modulus[0], 0UL)
  let (d1, b1) = sbb(r1, fp_modulus[1], b0)
  let (d2, b2) = sbb(r2, fp_modulus[2], b1)
  let (d3, b3) = sbb(r3, fp_modulus[3], b2)
  let (d4, b4) = sbb(r4, fp_modulus[4], b3)
  let (d5, b5) = sbb(r5, fp_modulus[5], b4)
  if b5 == 0UL {
    { l0: d0, l1: d1, l2: d2, l3: d3, l4: d4, l5: d5 }
  } else {
    { l0: r0, l1: r1, l2: r2, l3: r3, l4: r4, l5: r5 }
  }
}

fn Fp::add(self : Fp, other : Fp) -> Fp {
  let (r0, c0) = adc(self.l0, other.l0, 0UL)
  let (r1, c1) = adc(self.l1, other.l1, c0)
  let (r2, c2) = adc(self.l2, other.l2, c1)
  let (r3, c3) = adc(self.l3, other.l3, c2)
  let (r4, c4) = adc(self.l4, other.l4, c3)
  let (r5, _) = adc(self.l5, other.l5, c4)
  fp_sub_modulus_if_ge(r0, r1, r2, r3, r4, r5)
}

fn Fp::double(self : Fp) -> Fp {
  let r0 = self.l0 << 1
  let r1 = (self.l1 << 1) | (self.l0 >> 63)
  let r2 = (self.l2 << 1) | (self.l1 >> 63)
  let r3 = (self.l3 << 1) | (self.l2 >> 63)
  let r4 = (self.l4 << 1) | (self.l3 >> 63)
  let r5 = (self.l5 << 1) | (self.l4 >> 63)
  fp_sub_modulus_if_ge(r0, r1, r2, r3, r4, r5)
}

fn Fp::sub(self : Fp, other : Fp) -> Fp {
  let (d0, b0) = sbb(self.l0, other.l0, 0UL)
  let (d1, b1) = sbb(self.l1, other.l1, b0)
  let (d2, b2) = sbb(self.l2, other.l2, b1)
  let (d3, b3) = sbb(self.l3, other.l3, b2)
  let (d4, b4) = sbb(self.l4, other.l4, b3)
  let (d5, b5) = sbb(self.l5, other.l5, b4)
  if b5 == 0UL {
    { l0: d0, l1: d1, l2: d2, l3: d3, l4: d4, l5: d5 }
  } else {
    let (r0, c0) = adc(d0, fp_modulus[0], 0UL)
    let (r1, c1) = adc(d1, fp_modulus[1], c0)
    let (r2, c2) = adc(d2, fp_modulus[2], c1)
    let (r3, c3) = adc(d3, fp_modulus[3], c2)
    let (r4, c4) = adc(d4, fp_modulus[4], c3)
    let (r5, _) = adc(d5, fp_modulus[5], c4)
    { l0: r0, l1: r1, l2: r2, l3: r3, l4: r4, l5: r5 }
  }
}

fn Fp::neg(self : Fp) -> Fp {
  if self.is_zero() {
    self
  } else {
    let (d0, b0) = sbb(fp_modulus[0], self.l0, 0UL)
    let (d1, b1) = sbb(fp_modulus[1], self.l1, b0)
    let (d2, b2) = sbb(fp_modulus[2], self.l2, b1)
    let (d3, b3) = sbb(fp_modulus[3], self.l3, b2)
    let (d4, b4) = sbb(fp_modulus[4], self.l4, b3)
    let (d5, _) = sbb(fp_modulus[5], self.l5, b4)
    { l0: d0, l1: d1, l2: d2, l3: d3, l4: d4, l5: d5 }
  }
}

/// CIOS 6-limb Montgomery Multiplication: computes a * b * R^{-1} mod p.
/// Because p < 2^381 < 2^383, intermediate t6 never overflows UInt64.
fn Fp::mul(self : Fp, other : Fp) -> Fp {
  let b0 = other.l0
  let b1 = other.l1
  let b2 = other.l2
  let b3 = other.l3
  let b4 = other.l4
  let b5 = other.l5

  let p0 = fp_modulus[0]
  let p1 = fp_modulus[1]
  let p2 = fp_modulus[2]
  let p3 = fp_modulus[3]
  let p4 = fp_modulus[4]
  let p5 = fp_modulus[5]

  let mut t0 = 0UL
  let mut t1 = 0UL
  let mut t2 = 0UL
  let mut t3 = 0UL
  let mut t4 = 0UL
  let mut t5 = 0UL
  let mut t6 = 0UL

  // Unrolled 6 CIOS rounds for maximum register allocation & speed
  for round = 0; round < 6; round = round + 1 {
    let ai = match round {
      0 => self.l0
      1 => self.l1
      2 => self.l2
      3 => self.l3
      4 => self.l4
      _ => self.l5
    }
    let (u0, c0) = mac(t0, ai, b0, 0UL)
    let (u1, c1) = mac(t1, ai, b1, c0)
    let (u2, c2) = mac(t2, ai, b2, c1)
    let (u3, c3) = mac(t3, ai, b3, c2)
    let (u4, c4) = mac(t4, ai, b4, c3)
    let (u5, c5) = mac(t5, ai, b5, c4)
    let u6 = t6 + c5

    let m = u0 * INV_P
    let (_, mc0) = mac(u0, m, p0, 0UL)
    let (v0, mc1) = mac(u1, m, p1, mc0)
    let (v1, mc2) = mac(u2, m, p2, mc1)
    let (v2, mc3) = mac(u3, m, p3, mc2)
    let (v3, mc4) = mac(u4, m, p4, mc3)
    let (v4, mc5) = mac(u5, m, p5, mc4)
    let (v5, v6) = adc(u6, mc5, 0UL)

    t0 = v0; t1 = v1; t2 = v2; t3 = v3; t4 = v4; t5 = v5; t6 = v6
  }

  fp_sub_modulus_if_ge(t0, t1, t2, t3, t4, t5)
}

fn Fp::sqr(self : Fp) -> Fp {
  self.mul(self)
}

/// Converts from Montgomery form back to canonical integer limbs in [0, p).
fn Fp::from_mont(self : Fp) -> Fp {
  let one_raw : Fp = { l0: 1UL, l1: 0UL, l2: 0UL, l3: 0UL, l4: 0UL, l5: 0UL }
  self.mul(one_raw)
}

/// Modular inverse in Fp via Fermat's Little Theorem a^{p-2} mod p.
fn Fp::inv(self : Fp) -> Fp {
  let mut res = Fp::one()
  let mut base = self
  for limb_idx = 0; limb_idx < 6; limb_idx = limb_idx + 1 {
    let w = fp_p_minus_2[limb_idx]
    let top_bit = if limb_idx == 5 { 61 } else { 64 }
    for b = 0; b < top_bit; b = b + 1 {
      if ((w >> b) & 1UL) != 0UL {
        res = res.mul(base)
      }
      base = base.sqr()
    }
  }
  res
}
