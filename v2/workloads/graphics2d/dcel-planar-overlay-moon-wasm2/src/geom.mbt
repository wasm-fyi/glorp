// ============================================================================
// Exact Rational Geometry (BigInt) & Robust Orientation / Intersection Predicates
// ============================================================================

fn gcd_bi(a0 : @bigint.BigInt, b0 : @bigint.BigInt) -> @bigint.BigInt {
  let mut a = if a0 < 0N { -a0 } else { a0 }
  let mut b = if b0 < 0N { -b0 } else { b0 }
  while b > 0N {
    let t = a % b
    a = b
    b = t
  }
  if a == 0N { 1N } else { a }
}

priv struct Rat {
  num : @bigint.BigInt
  den : @bigint.BigInt
}

fn Rat::new(n : @bigint.BigInt, d : @bigint.BigInt) -> Rat {
  if d == 0N {
    return { num: 0N, den: 1N }
  }
  let (nn, dd) = if d < 0N { (-n, -d) } else { (n, d) }
  if nn == 0N {
    return { num: 0N, den: 1N }
  }
  let g = gcd_bi(nn, dd)
  { num: nn / g, den: dd / g }
}

fn Rat::from_int(v : Int) -> Rat {
  { num: @bigint.BigInt::from_int(v), den: 1N }
}

fn Rat::zero() -> Rat {
  { num: 0N, den: 1N }
}

fn Rat::one() -> Rat {
  { num: 1N, den: 1N }
}

fn Rat::add(self : Rat, o : Rat) -> Rat {
  if self.den == o.den {
    Rat::new(self.num + o.num, self.den)
  } else {
    Rat::new(self.num * o.den + o.num * self.den, self.den * o.den)
  }
}

fn Rat::sub(self : Rat, o : Rat) -> Rat {
  if self.den == o.den {
    Rat::new(self.num - o.num, self.den)
  } else {
    Rat::new(self.num * o.den - o.num * self.den, self.den * o.den)
  }
}

fn Rat::mul(self : Rat, o : Rat) -> Rat {
  Rat::new(self.num * o.num, self.den * o.den)
}

fn Rat::div(self : Rat, o : Rat) -> Rat {
  Rat::new(self.num * o.den, self.den * o.num)
}

fn Rat::cmp(self : Rat, o : Rat) -> Int {
  let lhs = self.num * o.den
  let rhs = o.num * self.den
  if lhs < rhs {
    -1
  } else if lhs > rhs {
    1
  } else {
    0
  }
}

fn Rat::sign(self : Rat) -> Int {
  if self.num < 0N {
    -1
  } else if self.num > 0N {
    1
  } else {
    0
  }
}

fn Rat::to_double(self : Rat) -> Double {
  // Exact 1e6 fixed-point scale for fast deterministic hashing / bbox
  let scaled = (self.num * 1000000N) / self.den
  scaled.to_int().to_double() / 1000000.0
}

fn Rat::hash(self : Rat, seed : UInt64) -> UInt64 {
  let mut h = seed
  let n64 = (self.num % 4294967291N).to_int().to_uint64()
  let d64 = (self.den % 4294967291N).to_int().to_uint64()
  h = (h ^ n64) * 1099511628211UL
  h = (h ^ d64) * 1099511628211UL
  h
}

priv struct Pt {
  x : Rat
  y : Rat
}

fn Pt::from_ints(x : Int, y : Int) -> Pt {
  { x: Rat::from_int(x), y: Rat::from_int(y) }
}

fn Pt::eq(self : Pt, o : Pt) -> Bool {
  self.x.cmp(o.x) == 0 && self.y.cmp(o.y) == 0
}

fn Pt::cmp_lex(self : Pt, o : Pt) -> Int {
  let cx = self.x.cmp(o.x)
  if cx != 0 {
    cx
  } else {
    self.y.cmp(o.y)
  }
}

fn Pt::key_hash(self : Pt) -> UInt64 {
  let h = self.x.hash(14695981039346656037UL)
  self.y.hash(h)
}

fn pt_quadrant(dx : Rat, dy : Rat) -> Int {
  let sx = dx.sign()
  let sy = dy.sign()
  if sy > 0 || (sy == 0 && sx >= 0) {
    if sx >= 0 { 0 } else { 1 }
  } else if sx <= 0 {
    2
  } else {
    3
  }
}

fn cmp_angle(dx1 : Rat, dy1 : Rat, dx2 : Rat, dy2 : Rat) -> Int {
  let q1 = pt_quadrant(dx1, dy1)
  let q2 = pt_quadrant(dx2, dy2)
  if q1 != q2 {
    return if q1 < q2 { -1 } else { 1 }
  }
  let cross = dx1.mul(dy2).sub(dy1.mul(dx2)).sign()
  if cross > 0 {
    -1
  } else if cross < 0 {
    1
  } else {
    0
  }
}

priv struct SegInput {
  a : Pt
  b : Pt
  from_a : Bool
  from_b : Bool
}

priv enum IntersectResult {
  NoHit
  PointHit(Rat, Rat, Pt) // t_on_seg1, t_on_seg2, point
  OverlapHit(Array[(Rat, Pt)], Array[(Rat, Pt)])
}

fn intersect_segments(p1 : Pt, p2 : Pt, q1 : Pt, q2 : Pt) -> IntersectResult {
  let r_x = p2.x.sub(p1.x)
  let r_y = p2.y.sub(p1.y)
  let s_x = q2.x.sub(q1.x)
  let s_y = q2.y.sub(q1.y)
  let denom = r_x.mul(s_y).sub(r_y.mul(s_x))
  let qpx = q1.x.sub(p1.x)
  let qpy = q1.y.sub(p1.y)
  let num_t = qpx.mul(s_y).sub(qpy.mul(s_x))

  if denom.sign() == 0 {
    if num_t.sign() != 0 {
      return NoHit
    }
    // Collinear segments: compute parameter intervals on p1->p2
    let use_x = r_x.sign() != 0
    let (p_len, q1_off, q2_off) = if use_x {
      (r_x, q1.x.sub(p1.x), q2.x.sub(p1.x))
    } else {
      (r_y, q1.y.sub(p1.y), q2.y.sub(p1.y))
    }
    if p_len.sign() == 0 {
      return NoHit
    }
    let t_q1 = q1_off.div(p_len)
    let t_q2 = q2_off.div(p_len)
    let t_lo = if t_q1.cmp(t_q2) <= 0 { t_q1 } else { t_q2 }
    let t_hi = if t_q1.cmp(t_q2) >= 0 { t_q1 } else { t_q2 }
    let zero = Rat::zero()
    let one = Rat::one()
    if t_hi.cmp(zero) < 0 || t_lo.cmp(one) > 0 {
      return NoHit
    }
    let s1_pts : Array[(Rat, Pt)] = []
    if t_lo.cmp(zero) > 0 && t_lo.cmp(one) < 0 {
      s1_pts.push((t_lo, { x: p1.x.add(r_x.mul(t_lo)), y: p1.y.add(r_y.mul(t_lo)) }))
    }
    if t_hi.cmp(zero) > 0 && t_hi.cmp(one) < 0 {
      s1_pts.push((t_hi, { x: p1.x.add(r_x.mul(t_hi)), y: p1.y.add(r_y.mul(t_hi)) }))
    }
    // Also project p1, p2 onto q1->q2
    let q_len = if s_x.sign() != 0 { s_x } else { s_y }
    let s2_pts : Array[(Rat, Pt)] = []
    if q_len.sign() != 0 {
      let u1 = if s_x.sign() != 0 { p1.x.sub(q1.x).div(q_len) } else { p1.y.sub(q1.y).div(q_len) }
      let u2 = if s_x.sign() != 0 { p2.x.sub(q1.x).div(q_len) } else { p2.y.sub(q1.y).div(q_len) }
      if u1.cmp(zero) > 0 && u1.cmp(one) < 0 {
        s2_pts.push((u1, p1))
      }
      if u2.cmp(zero) > 0 && u2.cmp(one) < 0 {
        s2_pts.push((u2, p2))
      }
    }
    return OverlapHit(s1_pts, s2_pts)
  }

  let t = num_t.div(denom)
  let u = qpx.mul(r_y).sub(qpy.mul(r_x)).div(denom)
  let zero = Rat::zero()
  let one = Rat::one()
  if t.cmp(zero) >= 0 && t.cmp(one) <= 0 && u.cmp(zero) >= 0 && u.cmp(one) <= 0 {
    let pt : Pt = {
      x: p1.x.add(r_x.mul(t)),
      y: p1.y.add(r_y.mul(t)),
    }
    PointHit(t, u, pt)
  } else {
    NoHit
  }
}

fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}
