///| Directed-rounding IEEE-754 Interval Arithmetic [lo, hi].

pub fn next_up(x : Double) -> Double {
  if x != x {
    return x // NaN
  }
  if x == 0.0 {
    return 1UL.reinterpret_as_double() // +min_subnormal
  }
  let bits = x.reinterpret_as_uint64()
  if x > 0.0 {
    (bits + 1UL).reinterpret_as_double()
  } else {
    (bits - 1UL).reinterpret_as_double()
  }
}

pub fn next_down(x : Double) -> Double {
  if x != x {
    return x // NaN
  }
  if x == 0.0 {
    return 0x8000000000000001UL.reinterpret_as_double() // -min_subnormal
  }
  let bits = x.reinterpret_as_uint64()
  if x > 0.0 {
    (bits - 1UL).reinterpret_as_double()
  } else {
    (bits + 1UL).reinterpret_as_double()
  }
}

pub struct Interval {
  lo : Double
  hi : Double
}

pub fn Interval::point(x : Double) -> Interval {
  { lo: x, hi: x }
}

pub fn Interval::new(lo : Double, hi : Double) -> Interval {
  { lo, hi }
}

pub fn Interval::neg(self : Interval) -> Interval {
  { lo: -self.hi, hi: -self.lo }
}

pub fn Interval::contains_zero(self : Interval) -> Bool {
  self.lo <= 0.0 && self.hi >= 0.0
}

pub fn Interval::width(self : Interval) -> Double {
  next_up(self.hi - self.lo)
}

pub fn Interval::mag(self : Interval) -> Double {
  let a = if self.lo < 0.0 { -self.lo } else { self.lo }
  let b = if self.hi < 0.0 { -self.hi } else { self.hi }
  if a > b { a } else { b }
}

pub fn Interval::contains_rat(self : Interval, r : Rat) -> Bool {
  Rat::from_f64_exact(self.lo).cmp(r) <= 0 && r.cmp(Rat::from_f64_exact(self.hi)) <= 0
}

pub fn Interval::add(self : Interval, o : Interval) -> Interval {
  { lo: next_down(self.lo + o.lo), hi: next_up(self.hi + o.hi) }
}

pub fn Interval::sub(self : Interval, o : Interval) -> Interval {
  { lo: next_down(self.lo - o.hi), hi: next_up(self.hi - o.lo) }
}

pub fn Interval::mul(self : Interval, o : Interval) -> Interval {
  let p1 = self.lo * o.lo
  let p2 = self.lo * o.hi
  let p3 = self.hi * o.lo
  let p4 = self.hi * o.hi
  let mut mn = p1
  if p2 < mn { mn = p2 }
  if p3 < mn { mn = p3 }
  if p4 < mn { mn = p4 }
  let mut mx = p1
  if p2 > mx { mx = p2 }
  if p3 > mx { mx = p3 }
  if p4 > mx { mx = p4 }
  { lo: next_down(mn), hi: next_up(mx) }
}

pub fn Interval::div(self : Interval, o : Interval) -> Interval {
  // Assumes 0 not in o
  let r_lo = next_down(1.0 / o.hi)
  let r_hi = next_up(1.0 / o.lo)
  self.mul({ lo: r_lo, hi: r_hi })
}

pub fn Interval::det2(
  a : Interval,
  b : Interval,
  c : Interval,
  d : Interval,
) -> Interval {
  a.mul(d).sub(b.mul(c))
}
