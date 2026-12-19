// BLS12-381 Quadratic Extension Field Fp2 = Fp[u] / (u^2 + 1).

priv struct Fp2 {
  c0 : Fp
  c1 : Fp
}

fn Fp2::zero() -> Fp2 {
  { c0: Fp::zero(), c1: Fp::zero() }
}

fn Fp2::one() -> Fp2 {
  { c0: Fp::one(), c1: Fp::zero() }
}

fn Fp2::is_zero(self : Fp2) -> Bool {
  self.c0.is_zero() && self.c1.is_zero()
}

fn Fp2::eq(self : Fp2, other : Fp2) -> Bool {
  self.c0.eq(other.c0) && self.c1.eq(other.c1)
}

fn Fp2::add(self : Fp2, other : Fp2) -> Fp2 {
  { c0: self.c0.add(other.c0), c1: self.c1.add(other.c1) }
}

fn Fp2::sub(self : Fp2, other : Fp2) -> Fp2 {
  { c0: self.c0.sub(other.c0), c1: self.c1.sub(other.c1) }
}

fn Fp2::neg(self : Fp2) -> Fp2 {
  { c0: self.c0.neg(), c1: self.c1.neg() }
}

fn Fp2::double(self : Fp2) -> Fp2 {
  { c0: self.c0.double(), c1: self.c1.double() }
}

fn Fp2::conj(self : Fp2) -> Fp2 {
  { c0: self.c0, c1: self.c1.neg() }
}

fn Fp2::mul_fp(self : Fp2, s : Fp) -> Fp2 {
  { c0: self.c0.mul(s), c1: self.c1.mul(s) }
}

/// Karatsuba multiplication in Fp2: (a0 + a1*u)(b0 + b1*u) = (a0*b0 - a1*b1) + ((a0+a1)(b0+b1) - a0*b0 - a1*b1)*u
fn Fp2::mul(self : Fp2, other : Fp2) -> Fp2 {
  let aa = self.c0.mul(other.c0)
  let bb = self.c1.mul(other.c1)
  let ab = self.c0.add(self.c1).mul(other.c0.add(other.c1))
  { c0: aa.sub(bb), c1: ab.sub(aa).sub(bb) }
}

/// Complex squaring in Fp2: (a0 + a1*u)^2 = (a0 + a1)(a0 - a1) + (2*a0*a1)*u
fn Fp2::sqr(self : Fp2) -> Fp2 {
  let ab = self.c0.mul(self.c1)
  let c0 = self.c0.add(self.c1).mul(self.c0.sub(self.c1))
  { c0, c1: ab.double() }
}

/// Multiplication by non-residue xi = 1 + u: (a0 + a1*u)(1 + u) = (a0 - a1) + (a0 + a1)*u
fn Fp2::mul_by_xi(self : Fp2) -> Fp2 {
  { c0: self.c0.sub(self.c1), c1: self.c0.add(self.c1) }
}

fn Fp2::inv(self : Fp2) -> Fp2 {
  let norm = self.c0.sqr().add(self.c1.sqr())
  let t = norm.inv()
  { c0: self.c0.mul(t), c1: self.c1.neg().mul(t) }
}
