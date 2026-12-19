///| Tail-call GCD & hash mixer from bo_tailcall.wat
extern "wasm" fn bo_gcd_tail(a : Int64, b : Int64) -> Int64 = "env" "bo_gcd_tail"

///|
pub extern "wasm" fn bo_tail_mix(h : UInt64, x : UInt64, steps : Int) -> UInt64 = "env" "bo_tail_mix"

///| Exact reduced rational number num / den with den > 0
pub struct Rat {
  num : @bigint.BigInt
  den : @bigint.BigInt
}

///|
pub fn Rat::from_int(v : Int) -> Rat {
  { num: @bigint.BigInt::from_int(v), den: @bigint.BigInt::from_int(1) }
}

///|
fn gcd_big(a : @bigint.BigInt, b : @bigint.BigInt) -> @bigint.BigInt {
  let zero = @bigint.BigInt::from_int(0)
  let mut x = if a < zero { -a } else { a }
  let mut y = if b < zero { -b } else { b }
  if x.bit_length() <= 62 && y.bit_length() <= 62 {
    let g = bo_gcd_tail(x.to_int64(), y.to_int64())
    return @bigint.BigInt::from_int64(g)
  }
  while !y.is_zero() {
    let r = x % y
    x = y
    y = r
  }
  x
}

///|
pub fn Rat::new(n : @bigint.BigInt, d : @bigint.BigInt) -> Rat {
  let zero = @bigint.BigInt::from_int(0)
  if n.is_zero() {
    return { num: zero, den: @bigint.BigInt::from_int(1) }
  }
  let mut nn = n
  let mut dd = d
  if dd < zero {
    nn = -nn
    dd = -dd
  }
  let g = gcd_big(nn, dd)
  { num: nn / g, den: dd / g }
}

///|
pub fn Rat::cmp(self : Rat, other : Rat) -> Int {
  let lhs = self.num * other.den
  let rhs = other.num * self.den
  lhs.compare(rhs)
}

///|
pub impl Compare for Rat with compare(self : Rat, other : Rat) -> Int {
  self.cmp(other)
}

///|
pub impl Eq for Rat with equal(self : Rat, other : Rat) -> Bool {
  self.num * other.den == other.num * self.den
}

///|
pub fn Rat::add(self : Rat, o : Rat) -> Rat {
  Rat::new(self.num * o.den + o.num * self.den, self.den * o.den)
}

///|
pub fn Rat::sub(self : Rat, o : Rat) -> Rat {
  Rat::new(self.num * o.den - o.num * self.den, self.den * o.den)
}

///|
pub fn Rat::mul(self : Rat, o : Rat) -> Rat {
  Rat::new(self.num * o.num, self.den * o.den)
}

///|
pub fn Rat::div(self : Rat, o : Rat) -> Rat {
  Rat::new(self.num * o.den, self.den * o.num)
}

///| Exact rational 2D point ordered lexicographically (x, then y)
pub struct RatPoint {
  x : Rat
  y : Rat
}

///|
pub fn RatPoint::cmp(self : RatPoint, other : RatPoint) -> Int {
  let cx = self.x.cmp(other.x)
  if cx != 0 { cx } else { self.y.cmp(other.y) }
}

///|
pub impl Compare for RatPoint with compare(self : RatPoint, other : RatPoint) -> Int {
  self.cmp(other)
}

///|
pub impl Eq for RatPoint with equal(self : RatPoint, other : RatPoint) -> Bool {
  self.x == other.x && self.y == other.y
}

///| Canonical planar line segment with left endpoint <= right endpoint
pub struct Segment {
  id : Int
  x1 : Int64
  y1 : Int64
  x2 : Int64
  y2 : Int64
  is_vert : Bool
}

///|
pub fn Segment::new(id : Int, ax : Int, ay : Int, bx : Int, by : Int) -> Segment {
  let (x1, y1, x2, y2) = if ax < bx || (ax == bx && ay <= by) {
    (ax.to_int64(), ay.to_int64(), bx.to_int64(), by.to_int64())
  } else {
    (bx.to_int64(), by.to_int64(), ax.to_int64(), ay.to_int64())
  }
  { id, x1, y1, x2, y2, is_vert: x1 == x2 }
}

///| Evaluate exact y-coordinate of segment at sweep-line x (for vertical segments, returns y1)
pub fn Segment::eval_y(self : Segment, x : Rat) -> Rat {
  if self.is_vert {
    return Rat::new(@bigint.BigInt::from_int64(self.y1), @bigint.BigInt::from_int(1))
  }
  let x1b = @bigint.BigInt::from_int64(self.x1)
  let y1b = @bigint.BigInt::from_int64(self.y1)
  let dx = @bigint.BigInt::from_int64(self.x2 - self.x1)
  let dy = @bigint.BigInt::from_int64(self.y2 - self.y1)
  // y = y1 + (x - x1) * dy / dx
  let num = y1b * x.den * dx + (x.num - x1b * x.den) * dy
  let den = x.den * dx
  Rat::new(num, den)
}

///| Compare slopes of two non-vertical segments (or vertical = +infinity)
pub fn compare_slope(a : Segment, b : Segment) -> Int {
  if a.is_vert && b.is_vert {
    return 0
  }
  if a.is_vert {
    return 1
  }
  if b.is_vert {
    return -1
  }
  let dya = @bigint.BigInt::from_int64(a.y2 - a.y1)
  let dxa = @bigint.BigInt::from_int64(a.x2 - a.x1)
  let dyb = @bigint.BigInt::from_int64(b.y2 - b.y1)
  let dxb = @bigint.BigInt::from_int64(b.x2 - b.x1)
  (dya * dxb).compare(dyb * dxa)
}

///| Exact intersection of two segments (returns Some(point) if they cross or touch at a single point)
pub fn intersect_segments(a : Segment, b : Segment) -> RatPoint? {
  let ax1 = @bigint.BigInt::from_int64(a.x1)
  let ay1 = @bigint.BigInt::from_int64(a.y1)
  let ax2 = @bigint.BigInt::from_int64(a.x2)
  let ay2 = @bigint.BigInt::from_int64(a.y2)
  let bx1 = @bigint.BigInt::from_int64(b.x1)
  let by1 = @bigint.BigInt::from_int64(b.y1)
  let bx2 = @bigint.BigInt::from_int64(b.x2)
  let by2 = @bigint.BigInt::from_int64(b.y2)

  let dxa = ax2 - ax1
  let dya = ay2 - ay1
  let dxb = bx2 - bx1
  let dyb = by2 - by1
  let denom = dxa * dyb - dya * dxb
  let zero = @bigint.BigInt::from_int(0)
  if denom == zero {
    return None
  }
  let rx = bx1 - ax1
  let ry = by1 - ay1
  let t_num = rx * dyb - ry * dxb
  let u_num = rx * dya - ry * dxa

  let (t_ok, u_ok) = if denom >= zero {
    (t_num >= zero && t_num <= denom, u_num >= zero && u_num <= denom)
  } else {
    (t_num <= zero && t_num >= denom, u_num <= zero && u_num >= denom)
  }
  if !t_ok || !u_ok {
    return None
  }
  let ix = Rat::new(ax1 * denom + t_num * dxa, denom)
  let iy = Rat::new(ay1 * denom + t_num * dya, denom)
  Some({ x: ix, y: iy })
}
