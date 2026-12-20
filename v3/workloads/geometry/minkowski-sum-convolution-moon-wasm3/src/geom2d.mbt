pub struct Pt2 {
  x : Int64
  y : Int64
}

#derive(Eq, Hash)
pub struct Rat {
  num : Int64
  den : Int64
}

#derive(Eq, Hash)
pub struct RatPt {
  x : Rat
  y : Rat
}

pub struct Seg {
  a : Pt2
  b : Pt2
}

pub fn abs_i64(x : Int64) -> Int64 {
  if x < 0L { -x } else { x }
}

pub fn gcd_i64(a_in : Int64, b_in : Int64) -> Int64 {
  let mut a = abs_i64(a_in)
  let mut b = abs_i64(b_in)
  while b != 0L {
    let t = a % b
    a = b
    b = t
  }
  if a == 0L { 1L } else { a }
}

pub fn rat_make(num_in : Int64, den_in : Int64) -> Rat {
  let mut num = num_in
  let mut den = den_in
  if den < 0L {
    num = -num
    den = -den
  }
  let g = gcd_i64(num, den)
  { num: num / g, den: den / g }
}

pub fn rat_cmp(a : Rat, b : Rat) -> Int {
  let lhs = a.num * b.den
  let rhs = b.num * a.den
  if lhs < rhs { -1 } else if lhs > rhs { 1 } else { 0 }
}

pub fn rat_to_double(r : Rat) -> Double {
  r.num.to_double() / r.den.to_double()
}

pub fn cross_i64(ax : Int64, ay : Int64, bx : Int64, by : Int64) -> Int64 {
  ax * by - ay * bx
}

pub fn dot_i64(ax : Int64, ay : Int64, bx : Int64, by : Int64) -> Int64 {
  ax * bx + ay * by
}

pub fn same_dir(a : Pt2, b : Pt2) -> Bool {
  cross_i64(a.x, a.y, b.x, b.y) == 0L && dot_i64(a.x, a.y, b.x, b.y) > 0L
}

pub fn cmp_dir_ccw(d1 : Pt2, d2 : Pt2) -> Int {
  let h1 = if d1.y > 0L || (d1.y == 0L && d1.x > 0L) { 0 } else { 1 }
  let h2 = if d2.y > 0L || (d2.y == 0L && d2.x > 0L) { 0 } else { 1 }
  if h1 != h2 {
    return if h1 < h2 { -1 } else { 1 }
  }
  let c = cross_i64(d1.x, d1.y, d2.x, d2.y)
  if c > 0L { -1 } else if c < 0L { 1 } else { 0 }
}

fn strictly_between_ccw(d : Pt2, a : Pt2, b : Pt2) -> Bool {
  if same_dir(d, a) || same_dir(d, b) {
    return false
  }
  let c_ab = cross_i64(a.x, a.y, b.x, b.y)
  if c_ab > 0L {
    cross_i64(a.x, a.y, d.x, d.y) > 0L && cross_i64(d.x, d.y, b.x, b.y) > 0L
  } else if c_ab < 0L {
    !(cross_i64(b.x, b.y, d.x, d.y) >= 0L && cross_i64(d.x, d.y, a.x, a.y) >= 0L)
  } else {
    cross_i64(a.x, a.y, d.x, d.y) > 0L
  }
}

pub fn in_sector(d : Pt2, a : Pt2, b : Pt2, closed_start : Bool, closed_end : Bool) -> Bool {
  if same_dir(d, a) {
    return closed_start
  }
  if same_dir(d, b) {
    return closed_end
  }
  strictly_between_ccw(d, a, b)
}
