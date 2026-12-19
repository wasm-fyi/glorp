///| Exact univariate integer polynomial Z[x] stored dense in ascending degree order.

pub fn bi_zero() -> @bigint.BigInt {
  @bigint.BigInt::from_int(0)
}

pub fn bi_one() -> @bigint.BigInt {
  @bigint.BigInt::from_int(1)
}

pub fn bi_abs(a : @bigint.BigInt) -> @bigint.BigInt {
  let z = bi_zero()
  if a < z { -a } else { a }
}

pub fn bi_gcd(a : @bigint.BigInt, b : @bigint.BigInt) -> @bigint.BigInt {
  let mut x = bi_abs(a)
  let mut y = bi_abs(b)
  while !y.is_zero() {
    let r = x % y
    x = y
    y = r
  }
  x
}

pub fn bi_pow(base : @bigint.BigInt, exp : Int) -> @bigint.BigInt {
  let mut res = bi_one()
  let mut b = base
  let mut e = exp
  while e > 0 {
    if (e & 1) != 0 {
      res = res * b
    }
    e = e >> 1
    if e > 0 {
      b = b * b
    }
  }
  res
}

pub struct ZPoly {
  coeffs : Array[@bigint.BigInt]
}

fn trim_coeffs(arr : Array[@bigint.BigInt]) -> ZPoly {
  let mut n = arr.length()
  while n > 0 && arr[n - 1].is_zero() {
    n = n - 1
  }
  if n == arr.length() {
    { coeffs: arr }
  } else {
    let out : Array[@bigint.BigInt] = Array::make(n, bi_zero())
    for i = 0; i < n; i = i + 1 {
      out[i] = arr[i]
    }
    { coeffs: out }
  }
}

pub fn ZPoly::zero() -> ZPoly {
  { coeffs: [] }
}

pub fn ZPoly::from_ints(xs : Array[Int]) -> ZPoly {
  let out : Array[@bigint.BigInt] = Array::make(xs.length(), bi_zero())
  for i = 0; i < xs.length(); i = i + 1 {
    out[i] = @bigint.BigInt::from_int(xs[i])
  }
  trim_coeffs(out)
}

pub fn ZPoly::from_bigints(xs : Array[@bigint.BigInt]) -> ZPoly {
  trim_coeffs(xs)
}

pub fn ZPoly::is_zero(self : ZPoly) -> Bool {
  self.coeffs.length() == 0
}

pub fn ZPoly::deg(self : ZPoly) -> Int {
  self.coeffs.length() - 1
}

pub fn ZPoly::lc(self : ZPoly) -> @bigint.BigInt {
  if self.coeffs.length() == 0 {
    bi_zero()
  } else {
    self.coeffs[self.coeffs.length() - 1]
  }
}

pub fn ZPoly::add(self : ZPoly, other : ZPoly) -> ZPoly {
  let na = self.coeffs.length()
  let nb = other.coeffs.length()
  let n = if na > nb { na } else { nb }
  let z = bi_zero()
  let out : Array[@bigint.BigInt] = Array::make(n, z)
  for i = 0; i < n; i = i + 1 {
    let a = if i < na { self.coeffs[i] } else { z }
    let b = if i < nb { other.coeffs[i] } else { z }
    out[i] = a + b
  }
  trim_coeffs(out)
}

pub fn ZPoly::sub(self : ZPoly, other : ZPoly) -> ZPoly {
  let na = self.coeffs.length()
  let nb = other.coeffs.length()
  let n = if na > nb { na } else { nb }
  let z = bi_zero()
  let out : Array[@bigint.BigInt] = Array::make(n, z)
  for i = 0; i < n; i = i + 1 {
    let a = if i < na { self.coeffs[i] } else { z }
    let b = if i < nb { other.coeffs[i] } else { z }
    out[i] = a - b
  }
  trim_coeffs(out)
}

pub fn ZPoly::neg(self : ZPoly) -> ZPoly {
  let out : Array[@bigint.BigInt] = Array::make(self.coeffs.length(), bi_zero())
  for i = 0; i < self.coeffs.length(); i = i + 1 {
    out[i] = -self.coeffs[i]
  }
  { coeffs: out }
}

pub fn ZPoly::scale(self : ZPoly, c : @bigint.BigInt) -> ZPoly {
  if c.is_zero() || self.is_zero() {
    return ZPoly::zero()
  }
  let out : Array[@bigint.BigInt] = Array::make(self.coeffs.length(), bi_zero())
  for i = 0; i < self.coeffs.length(); i = i + 1 {
    out[i] = self.coeffs[i] * c
  }
  { coeffs: out }
}

pub fn ZPoly::div_exact_scalar(self : ZPoly, c : @bigint.BigInt) -> ZPoly {
  let out : Array[@bigint.BigInt] = Array::make(self.coeffs.length(), bi_zero())
  for i = 0; i < self.coeffs.length(); i = i + 1 {
    out[i] = self.coeffs[i] / c
  }
  trim_coeffs(out)
}

pub fn ZPoly::divides_scalar(self : ZPoly, c : @bigint.BigInt) -> Bool {
  if c.is_zero() {
    return false
  }
  for i = 0; i < self.coeffs.length(); i = i + 1 {
    if !(self.coeffs[i] % c).is_zero() {
      return false
    }
  }
  true
}

pub fn ZPoly::mul(self : ZPoly, other : ZPoly) -> ZPoly {
  if self.is_zero() || other.is_zero() {
    return ZPoly::zero()
  }
  let na = self.coeffs.length()
  let nb = other.coeffs.length()
  let out : Array[@bigint.BigInt] = Array::make(na + nb - 1, bi_zero())
  for i = 0; i < na; i = i + 1 {
    let ai = self.coeffs[i]
    if !ai.is_zero() {
      for j = 0; j < nb; j = j + 1 {
        out[i + j] = out[i + j] + ai * other.coeffs[j]
      }
    }
  }
  trim_coeffs(out)
}

pub fn ZPoly::deriv(self : ZPoly) -> ZPoly {
  if self.coeffs.length() <= 1 {
    return ZPoly::zero()
  }
  let n = self.coeffs.length() - 1
  let out : Array[@bigint.BigInt] = Array::make(n, bi_zero())
  for i = 0; i < n; i = i + 1 {
    out[i] = self.coeffs[i + 1] * @bigint.BigInt::from_int(i + 1)
  }
  trim_coeffs(out)
}

///| Non-negative content gcd(|c_0|, |c_1|, ..., |c_n|)
pub fn ZPoly::pos_content(self : ZPoly) -> @bigint.BigInt {
  let mut g = bi_zero()
  for i = 0; i < self.coeffs.length(); i = i + 1 {
    if !self.coeffs[i].is_zero() {
      g = bi_gcd(g, self.coeffs[i])
      if g == bi_one() {
        return g
      }
    }
  }
  g
}

///| Primitive part preserving sign
pub fn ZPoly::pos_primitive(self : ZPoly) -> ZPoly {
  if self.is_zero() {
    return self
  }
  let c = self.pos_content()
  self.div_exact_scalar(c)
}

///| Canonical primitive part with positive leading coefficient
pub fn ZPoly::primitive_pos_lc(self : ZPoly) -> ZPoly {
  let p = self.pos_primitive()
  if p.is_zero() {
    return p
  }
  if p.lc() < bi_zero() { p.neg() } else { p }
}

///| Exact pseudo-remainder R of A by B (deg A >= deg B) satisfying:
///|   lc(B)^(deg(A) - deg(B) + 1) * A = Q * B + R, deg(R) < deg(B)
pub fn ZPoly::pseudo_rem(self : ZPoly, b : ZPoly) -> ZPoly {
  let db = b.deg()
  if self.is_zero() || self.deg() < db {
    return self
  }
  let lb = b.lc()
  let r = self.coeffs.copy()
  let mut k = self.deg()
  while k >= db {
    let rk = if k < r.length() { r[k] } else { bi_zero() }
    // Scale all r[0..k-1] by lb, and subtract rk * b[j] at shift (k - db)
    for j = 0; j < k; j = j + 1 {
      r[j] = r[j] * lb
    }
    if k < r.length() {
      r[k] = bi_zero()
    }
    if !rk.is_zero() {
      let shift = k - db
      for j = 0; j < db; j = j + 1 {
        r[shift + j] = r[shift + j] - rk * b.coeffs[j]
      }
    }
    k = k - 1
  }
  trim_coeffs(r)
}

///| Exact polynomial division in Z[x]: returns Some(Q) iff B divides A exactly.
pub fn ZPoly::exact_div_opt(self : ZPoly, b : ZPoly) -> ZPoly? {
  if b.is_zero() {
    return None
  }
  if self.is_zero() {
    return Some(ZPoly::zero())
  }
  let da = self.deg()
  let db = b.deg()
  if da < db {
    return None
  }
  let lb = b.lc()
  let r = self.coeffs.copy()
  let q : Array[@bigint.BigInt] = Array::make(da - db + 1, bi_zero())
  let mut k = da
  while k >= db {
    let rk = r[k]
    if !(rk % lb).is_zero() {
      return None
    }
    let qk = rk / lb
    q[k - db] = qk
    if !qk.is_zero() {
      let shift = k - db
      for j = 0; j <= db; j = j + 1 {
        r[shift + j] = r[shift + j] - qk * b.coeffs[j]
      }
    }
    k = k - 1
  }
  for i = 0; i < r.length(); i = i + 1 {
    if !r[i].is_zero() {
      return None
    }
  }
  Some(trim_coeffs(q))
}
