// BLS12-381 Cubic Extension Field Fp6 = Fp2[v] / (v^3 - (1 + u))
// with exact Montgomery-form Frobenius coefficients.

let frob_c1_1_c1 : FixedArray[UInt64] = [
  0xcd03c9e48671f071UL, 0x5dab22461fcda5d2UL, 0x587042afd3851b95UL,
  0x8eb60ebe01bacb9eUL, 0x03f97d6e83d050d2UL, 0x18f0206554638741UL,
]

let frob_c1_2_c0 : FixedArray[UInt64] = [
  0x890dc9e4867545c3UL, 0x2af322533285a5d5UL, 0x50880866309b7e2cUL,
  0xa20d1b8c7e881024UL, 0x14e4f04fe2db9068UL, 0x14e56d3f1564853aUL,
]

let frob_c2_1_c0 : FixedArray[UInt64] = [
  0x30f1361b798a64e8UL, 0xf3b8ddab7ece5a2aUL, 0x16a8ca3ac61577f7UL,
  0xc26a2ff874fd029bUL, 0x3636b76660701c6eUL, 0x051ba4ab241b6160UL,
]

let frob_c2_2_c0 : FixedArray[UInt64] = [
  0xcd03c9e48671f071UL, 0x5dab22461fcda5d2UL, 0x587042afd3851b95UL,
  0x8eb60ebe01bacb9eUL, 0x03f97d6e83d050d2UL, 0x18f0206554638741UL,
]

priv struct Fp6 {
  c0 : Fp2
  c1 : Fp2
  c2 : Fp2
}

fn Fp6::zero() -> Fp6 {
  { c0: Fp2::zero(), c1: Fp2::zero(), c2: Fp2::zero() }
}

fn Fp6::one() -> Fp6 {
  { c0: Fp2::one(), c1: Fp2::zero(), c2: Fp2::zero() }
}

fn Fp6::eq(self : Fp6, other : Fp6) -> Bool {
  self.c0.eq(other.c0) && self.c1.eq(other.c1) && self.c2.eq(other.c2)
}

fn Fp6::add(self : Fp6, other : Fp6) -> Fp6 {
  { c0: self.c0.add(other.c0), c1: self.c1.add(other.c1), c2: self.c2.add(other.c2) }
}

fn Fp6::sub(self : Fp6, other : Fp6) -> Fp6 {
  { c0: self.c0.sub(other.c0), c1: self.c1.sub(other.c1), c2: self.c2.sub(other.c2) }
}

fn Fp6::neg(self : Fp6) -> Fp6 {
  { c0: self.c0.neg(), c1: self.c1.neg(), c2: self.c2.neg() }
}

fn Fp6::mul_by_v(self : Fp6) -> Fp6 {
  { c0: self.c2.mul_by_xi(), c1: self.c0, c2: self.c1 }
}

/// Karatsuba multiplication in Fp6 (6 Fp2 multiplications).
fn Fp6::mul(self : Fp6, other : Fp6) -> Fp6 {
  let v0 = self.c0.mul(other.c0)
  let v1 = self.c1.mul(other.c1)
  let v2 = self.c2.mul(other.c2)

  let t0 = self.c1.add(self.c2).mul(other.c1.add(other.c2)).sub(v1).sub(v2)
  let c0 = v0.add(t0.mul_by_xi())

  let t1 = self.c0.add(self.c1).mul(other.c0.add(other.c1)).sub(v0).sub(v1)
  let c1 = t1.add(v2.mul_by_xi())

  let t2 = self.c0.add(self.c2).mul(other.c0.add(other.c2)).sub(v0).sub(v2)
  let c2 = t2.add(v1)

  { c0, c1, c2 }
}

/// Chung-Hasan squaring in Fp6.
fn Fp6::sqr(self : Fp6) -> Fp6 {
  let s0 = self.c0.sqr()
  let ab = self.c0.mul(self.c1)
  let s1 = ab.double()
  let s2 = self.c0.sub(self.c1).add(self.c2).sqr()
  let bc = self.c1.mul(self.c2)
  let s3 = bc.double()
  let s4 = self.c2.sqr()

  let c0 = s0.add(s3.mul_by_xi())
  let c1 = s1.add(s4.mul_by_xi())
  let c2 = s1.add(s2).add(s3).sub(s0).sub(s4)
  { c0, c1, c2 }
}

/// Sparse Fp6 multiplication by (b0 + b1*v).
fn Fp6::mul_by_01(self : Fp6, b0 : Fp2, b1 : Fp2) -> Fp6 {
  let aa = self.c0.mul(b0)
  let bb = self.c1.mul(b1)
  let c0 = self.c2.mul(b1).mul_by_xi().add(aa)
  let c1 = self.c0.add(self.c1).mul(b0.add(b1)).sub(aa).sub(bb)
  let c2 = self.c2.mul(b0).add(bb)
  { c0, c1, c2 }
}

/// Sparse Fp6 multiplication by (b1*v).
fn Fp6::mul_by_1(self : Fp6, b1 : Fp2) -> Fp6 {
  { c0: self.c2.mul(b1).mul_by_xi(), c1: self.c0.mul(b1), c2: self.c1.mul(b1) }
}

fn Fp6::inv(self : Fp6) -> Fp6 {
  let c0 = self.c0.sqr().sub(self.c1.mul(self.c2).mul_by_xi())
  let c1 = self.c2.sqr().mul_by_xi().sub(self.c0.mul(self.c1))
  let c2 = self.c1.sqr().sub(self.c0.mul(self.c2))
  let t = self.c0.mul(c0).add(self.c2.mul(c1).add(self.c1.mul(c2)).mul_by_xi())
  let ti = t.inv()
  { c0: c0.mul(ti), c1: c1.mul(ti), c2: c2.mul(ti) }
}

fn Fp6::frob1(self : Fp6) -> Fp6 {
  let k1 : Fp2 = { c0: Fp::zero(), c1: Fp::from_limbs(frob_c1_1_c1) }
  let k2 = Fp::from_limbs(frob_c1_2_c0)
  {
    c0: self.c0.conj(),
    c1: self.c1.conj().mul(k1),
    c2: self.c2.conj().mul_fp(k2),
  }
}

fn Fp6::frob2(self : Fp6) -> Fp6 {
  let k1 = Fp::from_limbs(frob_c2_1_c0)
  let k2 = Fp::from_limbs(frob_c2_2_c0)
  {
    c0: self.c0,
    c1: self.c1.mul_fp(k1),
    c2: self.c2.mul_fp(k2),
  }
}
