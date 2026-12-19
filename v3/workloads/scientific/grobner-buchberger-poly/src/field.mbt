// Finite Field GF(p) Arithmetic & Polynomial Ring Context with Typed Monomial-Order Comparator

#derive(Eq)
pub enum MonomialOrder {
  GrevLex
  GrLex
  Lex
}

pub struct PolyRing {
  p : Int
  p64 : Int64
  nvars : Int
  order : MonomialOrder
  cmp_fn : (Monomial, Monomial) -> Int
}

pub fn PolyRing::new(p : Int, nvars : Int, order : MonomialOrder) -> PolyRing {
  let cmp_fn : (Monomial, Monomial) -> Int = match order {
    GrevLex => fn(a, b) { monomial_cmp_grevlex(a, b) }
    GrLex => fn(a, b) { monomial_cmp_grlex(a, b) }
    Lex => fn(a, b) { monomial_cmp_lex(a, b) }
  }
  { p, p64: p.to_int64(), nvars, order, cmp_fn }
}

pub fn PolyRing::norm(self : PolyRing, x : Int) -> Int {
  let r = x % self.p
  if r < 0 {
    r + self.p
  } else {
    r
  }
}

pub fn PolyRing::add(self : PolyRing, a : Int, b : Int) -> Int {
  let s = a + b
  if s >= self.p {
    s - self.p
  } else {
    s
  }
}

pub fn PolyRing::sub(self : PolyRing, a : Int, b : Int) -> Int {
  let d = a - b
  if d < 0 {
    d + self.p
  } else {
    d
  }
}

pub fn PolyRing::neg(self : PolyRing, a : Int) -> Int {
  if a == 0 {
    0
  } else {
    self.p - a
  }
}

pub fn PolyRing::mul(self : PolyRing, a : Int, b : Int) -> Int {
  ((a.to_int64() * b.to_int64()) % self.p64).to_int()
}

/// Extended Euclidean modular inverse in GF(p); returns (gcd, inv) as multi-value tuple
pub fn PolyRing::ext_gcd(self : PolyRing, a : Int) -> (Int, Int) {
  let mut old_r = a
  let mut r = self.p
  let mut old_s = 1
  let mut s = 0
  while r != 0 {
    let q = old_r / r
    let tmp_r = old_r - q * r
    old_r = r
    r = tmp_r
    let tmp_s = old_s - q * s
    old_s = s
    s = tmp_s
  }
  let inv = if old_s < 0 { old_s + self.p } else { old_s }
  (old_r, inv)
}

pub fn PolyRing::inv(self : PolyRing, a : Int) -> Int {
  let (_, inv) = self.ext_gcd(a)
  inv
}

pub fn PolyRing::div(self : PolyRing, a : Int, b : Int) -> Int {
  self.mul(a, self.inv(b))
}

pub fn PolyRing::cmp_mono(self : PolyRing, a : Monomial, b : Monomial) -> Int {
  (self.cmp_fn)(a, b)
}
