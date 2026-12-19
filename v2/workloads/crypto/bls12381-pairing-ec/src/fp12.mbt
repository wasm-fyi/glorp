// BLS12-381 Sextic Extension Field Fp12 = Fp6[w] / (w^2 - v)
// Features Karatsuba multiplication, sparse 014 line multiplication,
// Granger-Scott cyclotomic squaring, and Frobenius endomorphisms.

const BLS_U : UInt64 = 0xd201000000010000UL

let frob12_1_c0 : FixedArray[UInt64] = [
  0x07089552b319d465UL, 0xc6695f92b50a8313UL, 0x97e83cccd117228fUL,
  0xa35baecab2dc29eeUL, 0x1ce393ea5daace4dUL, 0x08f2220fb0fb66ebUL,
]

let frob12_1_c1 : FixedArray[UInt64] = [
  0xb2f66aad4ce5d646UL, 0x5842a06bfc497cecUL, 0xcf4895d42599d394UL,
  0xc11b9cba40a8e8d0UL, 0x2e3813cbe5a0de89UL, 0x110eefda88847fafUL,
]

let frob12_2_c0 : FixedArray[UInt64] = [
  0xecfb361b798dba3aUL, 0xc100ddb891865a2cUL, 0x0ec08ff1232bda8eUL,
  0xd5c13cc6f1ca4721UL, 0x47222a47bf7b5c04UL, 0x0110f184e51c5f59UL,
]

priv struct Fp12 {
  c0 : Fp6
  c1 : Fp6
}

fn Fp12::one() -> Fp12 {
  { c0: Fp6::one(), c1: Fp6::zero() }
}

fn Fp12::eq(self : Fp12, other : Fp12) -> Bool {
  self.c0.eq(other.c0) && self.c1.eq(other.c1)
}

fn Fp12::conj(self : Fp12) -> Fp12 {
  { c0: self.c0, c1: self.c1.neg() }
}

fn Fp12::mul(self : Fp12, other : Fp12) -> Fp12 {
  let aa = self.c0.mul(other.c0)
  let bb = self.c1.mul(other.c1)
  let c1 = self.c0.add(self.c1).mul(other.c0.add(other.c1)).sub(aa).sub(bb)
  let c0 = aa.add(bb.mul_by_v())
  { c0, c1 }
}

/// Complex squaring in Fp12 (2 Fp6 multiplications instead of 3).
fn Fp12::sqr(self : Fp12) -> Fp12 {
  let ab = self.c0.mul(self.c1)
  let c0 = self.c0.add(self.c1).mul(self.c0.add(self.c1.mul_by_v())).sub(ab).sub(ab.mul_by_v())
  let c1 = ab.add(ab)
  { c0, c1 }
}

/// Sparse Fp12 multiplication by M-type line element ((c0, c1, 0), (0, c4, 0)).
fn Fp12::mul_by_014(self : Fp12, c0 : Fp2, c1 : Fp2, c4 : Fp2) -> Fp12 {
  let aa = self.c0.mul_by_01(c0, c1)
  let bb = self.c1.mul_by_1(c4)
  let out_c1 = self.c0.add(self.c1).mul_by_01(c0, c1.add(c4)).sub(aa).sub(bb)
  let out_c0 = aa.add(bb.mul_by_v())
  { c0: out_c0, c1: out_c1 }
}

fn fp4_sqr(a : Fp2, b : Fp2) -> (Fp2, Fp2) {
  let t0 = a.sqr()
  let t1 = b.sqr()
  let c0 = t0.add(t1.mul_by_xi())
  let c1 = a.add(b).sqr().sub(t0).sub(t1)
  (c0, c1)
}

fn fp2_3x_sub_2y(x : Fp2, y : Fp2) -> Fp2 {
  let t = x.sub(y)
  t.double().add(x)
}

fn fp2_3x_add_2y(x : Fp2, y : Fp2) -> Fp2 {
  let t = x.add(y)
  t.double().add(x)
}

/// Granger-Scott cyclotomic squaring for elements in G_{Phi_6}(Fp2).
/// Computes f^2 in 6 Fp2 squarings (uses multi-value fp4_sqr).
fn Fp12::cyclotomic_sqr(self : Fp12) -> Fp12 {
  let g0 = self.c0.c0
  let g1 = self.c0.c1
  let g2 = self.c0.c2
  let h0 = self.c1.c0
  let h1 = self.c1.c1
  let h2 = self.c1.c2

  let (t0, t1) = fp4_sqr(g0, h1)
  let (t2, t3) = fp4_sqr(h0, g2)
  let (t4, t5) = fp4_sqr(g1, h2)

  let ng0 = fp2_3x_sub_2y(t0, g0)
  let nh1 = fp2_3x_add_2y(t1, h1)
  let ng1 = fp2_3x_sub_2y(t2, g1)
  let nh2 = fp2_3x_add_2y(t3, h2)
  let ng2 = fp2_3x_sub_2y(t4, g2)
  let nh0 = fp2_3x_add_2y(t5.mul_by_xi(), h0)

  { c0: { c0: ng0, c1: ng1, c2: ng2 }, c1: { c0: nh0, c1: nh1, c2: nh2 } }
}

fn Fp12::inv(self : Fp12) -> Fp12 {
  let t = self.c0.sqr().sub(self.c1.sqr().mul_by_v()).inv()
  { c0: self.c0.mul(t), c1: self.c1.mul(t).neg() }
}

fn Fp12::frob1(self : Fp12) -> Fp12 {
  let k : Fp2 = { c0: Fp::from_limbs(frob12_1_c0), c1: Fp::from_limbs(frob12_1_c1) }
  let c0 = self.c0.frob1()
  let c1 = self.c1.frob1()
  {
    c0,
    c1: { c0: c1.c0.mul(k), c1: c1.c1.mul(k), c2: c1.c2.mul(k) },
  }
}

fn Fp12::frob2(self : Fp12) -> Fp12 {
  let k = Fp::from_limbs(frob12_2_c0)
  let c0 = self.c0.frob2()
  let c1 = self.c1.frob2()
  {
    c0,
    c1: { c0: c1.c0.mul_fp(k), c1: c1.c1.mul_fp(k), c2: c1.c2.mul_fp(k) },
  }
}

/// Cyclotomic exponentiation by |x| = 0xd201000000010000.
fn Fp12::cyclotomic_pow_u(self : Fp12) -> Fp12 {
  let mut res = Fp12::one()
  for i = 63; i >= 0; i = i - 1 {
    res = res.cyclotomic_sqr()
    if ((BLS_U >> i) & 1UL) != 0UL {
      res = res.mul(self)
    }
  }
  res
}

/// Cyclotomic exponentiation by BLS parameter x = -u < 0 (via unitary conjugation).
fn Fp12::cyclotomic_pow_x(self : Fp12) -> Fp12 {
  self.cyclotomic_pow_u().conj()
}

/// General exponentiation by 64-bit unsigned scalar in Fp12.
fn Fp12::pow_u64(self : Fp12, exp : UInt64) -> Fp12 {
  let mut res = Fp12::one()
  let mut base = self
  let mut e = exp
  while e > 0UL {
    if (e & 1UL) != 0UL {
      res = res.mul(base)
    }
    base = base.cyclotomic_sqr()
    e = e >> 1
  }
  res
}
