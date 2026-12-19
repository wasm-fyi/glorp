// BLS12-381 Elliptic Curve Groups G1 (y^2 = x^3 + 4 over Fp)
// and G2 (y^2 = x^3 + 4(1+u) over Fp2) in Jacobian coordinates.

let g1_gen_x_limbs : FixedArray[UInt64] = [
  0x5cb38790fd530c16UL, 0x7817fc679976fff5UL, 0x154f95c7143ba1c1UL,
  0xf0ae6acdf3d0e747UL, 0xedce6ecc21dbf440UL, 0x120177419e0bfb75UL,
]

let g1_gen_y_limbs : FixedArray[UInt64] = [
  0xbaac93d50ce72271UL, 0x8c22631a7918fd8eUL, 0xdd595f13570725ceUL,
  0x51ac582950405194UL, 0x0e1c8c3fad0059c0UL, 0x0bbc3efc5008a26aUL,
]

let g2_gen_x_c0_limbs : FixedArray[UInt64] = [
  0xf5f28fa202940a10UL, 0xb3f5fb2687b4961aUL, 0xa1a893b53e2ae580UL,
  0x9894999d1a3caee9UL, 0x6f67b7631863366bUL, 0x058191924350bcd7UL,
]

let g2_gen_x_c1_limbs : FixedArray[UInt64] = [
  0xa5a9c0759e23f606UL, 0xaaa0c59dbccd60c3UL, 0x3bb17e18e2867806UL,
  0x1b1ab6cc8541b367UL, 0xc2b6ed0ef2158547UL, 0x11922a097360edf3UL,
]

let g2_gen_y_c0_limbs : FixedArray[UInt64] = [
  0x4c730af860494c4aUL, 0x597cfa1f5e369c5aUL, 0xe7e6856caa0a635aUL,
  0xbbefb5e96e0d495fUL, 0x07d3a975f0ef25a2UL, 0x0083fd8e7e80dae5UL,
]

let g2_gen_y_c1_limbs : FixedArray[UInt64] = [
  0xadc0fc92df64b05dUL, 0x18aa270a2b1461dcUL, 0x86adac6a3be4eba0UL,
  0x79495c4ec93da33aUL, 0xe7175850a43ccaedUL, 0x0b2bc2a163de1bf2UL,
]

priv struct G1Affine {
  x : Fp
  y : Fp
  infinity : Bool
}

priv struct G1Jac {
  x : Fp
  y : Fp
  z : Fp
}

fn G1Affine::generator() -> G1Affine {
  { x: Fp::from_limbs(g1_gen_x_limbs), y: Fp::from_limbs(g1_gen_y_limbs), infinity: false }
}

fn G1Affine::neg(self : G1Affine) -> G1Affine {
  if self.infinity { self } else { { x: self.x, y: self.y.neg(), infinity: false } }
}

fn G1Affine::is_on_curve(self : G1Affine) -> Bool {
  if self.infinity {
    return true
  }
  let lhs = self.y.sqr()
  let rhs = self.x.sqr().mul(self.x).add(Fp::four())
  lhs.eq(rhs)
}

fn G1Affine::to_jac(self : G1Affine) -> G1Jac {
  if self.infinity {
    G1Jac::identity()
  } else {
    { x: self.x, y: self.y, z: Fp::one() }
  }
}

fn G1Jac::identity() -> G1Jac {
  { x: Fp::one(), y: Fp::one(), z: Fp::zero() }
}

fn G1Jac::is_identity(self : G1Jac) -> Bool {
  self.z.is_zero()
}

fn G1Jac::neg(self : G1Jac) -> G1Jac {
  { x: self.x, y: self.y.neg(), z: self.z }
}

/// Jacobian doubling for a = 0 curve: dbl-2009-l (2M + 5S).
fn G1Jac::double(self : G1Jac) -> G1Jac {
  if self.is_identity() || self.y.is_zero() {
    return G1Jac::identity()
  }
  let a = self.x.sqr()
  let b = self.y.sqr()
  let c = b.sqr()
  let d = self.x.add(b).sqr().sub(a).sub(c).double()
  let e = a.double().add(a)
  let f = e.sqr()
  let x3 = f.sub(d.double())
  let c8 = c.double().double().double()
  let y3 = e.mul(d.sub(x3)).sub(c8)
  let z3 = self.y.mul(self.z).double()
  { x: x3, y: y3, z: z3 }
}

fn G1Jac::add(self : G1Jac, other : G1Jac) -> G1Jac {
  if self.is_identity() { return other }
  if other.is_identity() { return self }
  let z1z1 = self.z.sqr()
  let z2z2 = other.z.sqr()
  let u1 = self.x.mul(z2z2)
  let u2 = other.x.mul(z1z1)
  let s1 = self.y.mul(other.z).mul(z2z2)
  let s2 = other.y.mul(self.z).mul(z1z1)
  if u1.eq(u2) {
    if s1.eq(s2) {
      return self.double()
    } else {
      return G1Jac::identity()
    }
  }
  let h = u2.sub(u1)
  let i = h.double().sqr()
  let j = h.mul(i)
  let r = s2.sub(s1).double()
  let v = u1.mul(i)
  let x3 = r.sqr().sub(j).sub(v.double())
  let y3 = r.mul(v.sub(x3)).sub(s1.mul(j).double())
  let z3 = self.z.add(other.z).sqr().sub(z1z1).sub(z2z2).mul(h)
  { x: x3, y: y3, z: z3 }
}

fn G1Jac::scalar_mul(self : G1Jac, k : UInt64) -> G1Jac {
  let mut acc = G1Jac::identity()
  let mut cur = self
  let mut s = k
  while s > 0UL {
    if (s & 1UL) != 0UL {
      acc = acc.add(cur)
    }
    cur = cur.double()
    s = s >> 1
  }
  acc
}

fn G1Jac::to_affine(self : G1Jac) -> G1Affine {
  if self.is_identity() {
    return { x: Fp::zero(), y: Fp::zero(), infinity: true }
  }
  let zinv = self.z.inv()
  let zinv2 = zinv.sqr()
  let zinv3 = zinv2.mul(zinv)
  { x: self.x.mul(zinv2), y: self.y.mul(zinv3), infinity: false }
}

// --- G2 over Fp2: y^2 = x^3 + 4(1 + u) ---

priv struct G2Affine {
  x : Fp2
  y : Fp2
  infinity : Bool
}

priv struct G2Jac {
  x : Fp2
  y : Fp2
  z : Fp2
}

fn G2Affine::generator() -> G2Affine {
  {
    x: { c0: Fp::from_limbs(g2_gen_x_c0_limbs), c1: Fp::from_limbs(g2_gen_x_c1_limbs) },
    y: { c0: Fp::from_limbs(g2_gen_y_c0_limbs), c1: Fp::from_limbs(g2_gen_y_c1_limbs) },
    infinity: false,
  }
}

fn G2Affine::is_on_curve(self : G2Affine) -> Bool {
  if self.infinity {
    return true
  }
  let b_twist : Fp2 = { c0: Fp::four(), c1: Fp::four() }
  let lhs = self.y.sqr()
  let rhs = self.x.sqr().mul(self.x).add(b_twist)
  lhs.eq(rhs)
}

fn G2Affine::to_jac(self : G2Affine) -> G2Jac {
  if self.infinity {
    G2Jac::identity()
  } else {
    { x: self.x, y: self.y, z: Fp2::one() }
  }
}

fn G2Jac::identity() -> G2Jac {
  { x: Fp2::one(), y: Fp2::one(), z: Fp2::zero() }
}

fn G2Jac::is_identity(self : G2Jac) -> Bool {
  self.z.is_zero()
}

fn G2Jac::double(self : G2Jac) -> G2Jac {
  if self.is_identity() || self.y.is_zero() {
    return G2Jac::identity()
  }
  let a = self.x.sqr()
  let b = self.y.sqr()
  let c = b.sqr()
  let d = self.x.add(b).sqr().sub(a).sub(c).double()
  let e = a.double().add(a)
  let f = e.sqr()
  let x3 = f.sub(d.double())
  let c8 = c.double().double().double()
  let y3 = e.mul(d.sub(x3)).sub(c8)
  let z3 = self.y.mul(self.z).double()
  { x: x3, y: y3, z: z3 }
}

fn G2Jac::add(self : G2Jac, other : G2Jac) -> G2Jac {
  if self.is_identity() { return other }
  if other.is_identity() { return self }
  let z1z1 = self.z.sqr()
  let z2z2 = other.z.sqr()
  let u1 = self.x.mul(z2z2)
  let u2 = other.x.mul(z1z1)
  let s1 = self.y.mul(other.z).mul(z2z2)
  let s2 = other.y.mul(self.z).mul(z1z1)
  if u1.eq(u2) {
    if s1.eq(s2) {
      return self.double()
    } else {
      return G2Jac::identity()
    }
  }
  let h = u2.sub(u1)
  let i = h.double().sqr()
  let j = h.mul(i)
  let r = s2.sub(s1).double()
  let v = u1.mul(i)
  let x3 = r.sqr().sub(j).sub(v.double())
  let y3 = r.mul(v.sub(x3)).sub(s1.mul(j).double())
  let z3 = self.z.add(other.z).sqr().sub(z1z1).sub(z2z2).mul(h)
  { x: x3, y: y3, z: z3 }
}

fn G2Jac::scalar_mul(self : G2Jac, k : UInt64) -> G2Jac {
  let mut acc = G2Jac::identity()
  let mut cur = self
  let mut s = k
  while s > 0UL {
    if (s & 1UL) != 0UL {
      acc = acc.add(cur)
    }
    cur = cur.double()
    s = s >> 1
  }
  acc
}

fn G2Jac::to_affine(self : G2Jac) -> G2Affine {
  if self.is_identity() {
    return { x: Fp2::zero(), y: Fp2::zero(), infinity: true }
  }
  let zinv = self.z.inv()
  let zinv2 = zinv.sqr()
  let zinv3 = zinv2.mul(zinv)
  { x: self.x.mul(zinv2), y: self.y.mul(zinv3), infinity: false }
}
