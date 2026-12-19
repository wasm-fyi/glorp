///| Exact reduced rational number num / den with den > 0 backed by BigInt.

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

pub struct Rat {
  num : @bigint.BigInt
  den : @bigint.BigInt
}

pub fn Rat::zero() -> Rat {
  { num: bi_zero(), den: bi_one() }
}

pub fn Rat::one() -> Rat {
  { num: bi_one(), den: bi_one() }
}

pub fn Rat::from_int(v : Int) -> Rat {
  { num: @bigint.BigInt::from_int(v), den: bi_one() }
}

pub fn Rat::new(n : @bigint.BigInt, d : @bigint.BigInt) -> Rat {
  let z = bi_zero()
  if n.is_zero() {
    return Rat::zero()
  }
  let mut nn = n
  let mut dd = d
  if dd < z {
    nn = -nn
    dd = -dd
  }
  let g = bi_gcd(nn, dd)
  { num: nn / g, den: dd / g }
}

pub fn Rat::from_pair(n : Int, d : Int) -> Rat {
  Rat::new(@bigint.BigInt::from_int(n), @bigint.BigInt::from_int(d))
}

pub fn Rat::is_zero(self : Rat) -> Bool {
  self.num.is_zero()
}

pub fn Rat::neg(self : Rat) -> Rat {
  if self.num.is_zero() { self } else { { num: -self.num, den: self.den } }
}

pub fn Rat::abs(self : Rat) -> Rat {
  if self.num < bi_zero() { self.neg() } else { self }
}

pub fn Rat::cmp(self : Rat, other : Rat) -> Int {
  (self.num * other.den).compare(other.num * self.den)
}

pub fn Rat::add(self : Rat, other : Rat) -> Rat {
  if self.is_zero() { return other }
  if other.is_zero() { return self }
  Rat::new(self.num * other.den + other.num * self.den, self.den * other.den)
}

pub fn Rat::sub(self : Rat, other : Rat) -> Rat {
  if other.is_zero() { return self }
  if self.is_zero() { return other.neg() }
  Rat::new(self.num * other.den - other.num * self.den, self.den * other.den)
}

pub fn Rat::mul(self : Rat, other : Rat) -> Rat {
  if self.is_zero() || other.is_zero() {
    return Rat::zero()
  }
  let g1 = bi_gcd(self.num, other.den)
  let g2 = bi_gcd(other.num, self.den)
  let n = (self.num / g1) * (other.num / g2)
  let d = (self.den / g2) * (other.den / g1)
  { num: n, den: d }
}

pub fn Rat::div(self : Rat, other : Rat) -> Rat {
  if self.is_zero() {
    return Rat::zero()
  }
  let g1 = bi_gcd(self.num, other.num)
  let g2 = bi_gcd(self.den, other.den)
  let mut n = (self.num / g1) * (other.den / g2)
  let mut d = (self.den / g2) * (other.num / g1)
  if d < bi_zero() {
    n = -n
    d = -d
  }
  { num: n, den: d }
}

fn pow2_scale(exp : Int) -> Double {
  let mut v = 1.0
  let mut e = exp
  while e > 0 {
    v = v * 2.0
    e = e - 1
  }
  while e < 0 {
    v = v * 0.5
    e = e + 1
  }
  v
}

///| Converts a BigInt magnitude to exact [lo, hi] * 2^shift bounds in 50-bit IEEE-754 precision.
fn bigint_to_f64_bounds(x : @bigint.BigInt) -> (Double, Double, Int) {
  let bl = x.bit_length()
  let shift = if bl > 50 { bl - 50 } else { 0 }
  let lo_bi = x >> shift
  let rem = x - (lo_bi << shift)
  let hi_bi = if rem.is_zero() { lo_bi } else { lo_bi + bi_one() }
  let lo_d = lo_bi.to_int64().to_double()
  let hi_d = hi_bi.to_int64().to_double()
  (lo_d, hi_d, shift)
}

///| Converts exact rational to a sound directed-rounding IEEE-754 Interval.
pub fn Rat::to_interval(self : Rat) -> Interval {
  if self.is_zero() {
    return Interval::point(0.0)
  }
  let is_neg = self.num < bi_zero()
  let (n_lo, n_hi, sn) = bigint_to_f64_bounds(bi_abs(self.num))
  let (d_lo, d_hi, sd) = bigint_to_f64_bounds(self.den)
  let scale = pow2_scale(sn - sd)
  // Two-step outward rounding guarantees mathematical containment
  let q_lo = next_down(next_down(n_lo / d_hi) * scale)
  let q_hi = next_up(next_up(n_hi / d_lo) * scale)
  if is_neg {
    { lo: -q_hi, hi: -q_lo }
  } else {
    { lo: q_lo, hi: q_hi }
  }
}

pub fn Rat::to_f64(self : Rat) -> Double {
  let iv = self.to_interval()
  0.5 * (iv.lo + iv.hi)
}

///| Converts an IEEE-754 Double (finite) to an exact Rat.
pub fn Rat::from_f64_exact(x : Double) -> Rat {
  if x == 0.0 {
    return Rat::zero()
  }
  let bits = x.reinterpret_as_uint64()
  let neg = (bits >> 63) != 0UL
  let exp_bits = ((bits >> 52) & 0x7FFUL).to_int()
  let frac = bits & 0x000FFFFFFFFFFFFFUL
  let (mant, exp) = if exp_bits == 0 {
    (frac, -1074)
  } else {
    (frac | 0x0010000000000000UL, exp_bits - 1023 - 52)
  }
  let mut num = @bigint.BigInt::from_uint64(mant)
  let mut den = bi_one()
  if exp >= 0 {
    num = num << exp
  } else {
    den = den << (-exp)
  }
  if neg {
    num = -num
  }
  Rat::new(num, den)
}
