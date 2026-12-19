pub const PI : Double = 3.14159265358979323846
pub const TAU : Double = 6.28318530717958647692
pub const INV_PI : Double = 0.31830988618379067154
pub const LN2 : Double = 0.69314718055994530942

pub suberror SvgfError {
  DisocclusionOutOfBounds
}

pub struct Vec3 {
  x : Double
  y : Double
  z : Double
}

pub fn Vec3::new(x : Double, y : Double, z : Double) -> Vec3 {
  { x, y, z }
}

pub fn Vec3::zero() -> Vec3 {
  { x: 0.0, y: 0.0, z: 0.0 }
}

pub fn Vec3::add(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x + o.x, y: self.y + o.y, z: self.z + o.z }
}

pub fn Vec3::sub(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x - o.x, y: self.y - o.y, z: self.z - o.z }
}

pub fn Vec3::mul(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x * o.x, y: self.y * o.y, z: self.z * o.z }
}

pub fn Vec3::scale(self : Vec3, s : Double) -> Vec3 {
  { x: self.x * s, y: self.y * s, z: self.z * s }
}

pub fn Vec3::neg(self : Vec3) -> Vec3 {
  { x: -self.x, y: -self.y, z: -self.z }
}

pub fn Vec3::dot(self : Vec3, o : Vec3) -> Double {
  self.x * o.x + self.y * o.y + self.z * o.z
}

pub fn Vec3::cross(self : Vec3, o : Vec3) -> Vec3 {
  {
    x: self.y * o.z - self.z * o.y,
    y: self.z * o.x - self.x * o.z,
    z: self.x * o.y - self.y * o.x,
  }
}

pub fn Vec3::len_sq(self : Vec3) -> Double {
  self.dot(self)
}

pub fn Vec3::len(self : Vec3) -> Double {
  self.len_sq().sqrt()
}

pub fn Vec3::norm(self : Vec3) -> Vec3 {
  let l = self.len()
  if l > 1.0e-12 {
    self.scale(1.0 / l)
  } else {
    { x: 0.0, y: 1.0, z: 0.0 }
  }
}

pub fn Vec3::luminance(self : Vec3) -> Double {
  0.2126 * self.x + 0.7152 * self.y + 0.0722 * self.z
}

pub fn abs_d(x : Double) -> Double {
  if x < 0.0 { -x } else { x }
}

pub fn min_d(a : Double, b : Double) -> Double {
  if a < b { a } else { b }
}

pub fn max_d(a : Double, b : Double) -> Double {
  if a > b { a } else { b }
}

pub fn clamp_d(x : Double, lo : Double, hi : Double) -> Double {
  if x < lo { lo } else if x > hi { hi } else { x }
}

pub fn sin_d(angle : Double) -> Double {
  let k = (angle / TAU).floor()
  let mut x = angle - k * TAU
  if x > PI {
    x = x - TAU
  }
  if x > PI * 0.5 {
    x = PI - x
  } else if x < -PI * 0.5 {
    x = -PI - x
  }
  let x2 = x * x
  let x3 = x2 * x
  let x5 = x3 * x2
  let x7 = x5 * x2
  let x9 = x7 * x2
  x - x3 / 6.0 + x5 / 120.0 - x7 / 5040.0 + x9 / 362880.0
}

pub fn cos_d(angle : Double) -> Double {
  sin_d(angle + PI * 0.5)
}

pub fn exp_d(x_in : Double) -> Double {
  let x = clamp_d(x_in, -32.0, 20.0)
  let kf = (x / LN2 + 0.5).floor()
  let k = kf.to_int()
  let r = x - kf * LN2
  let mut term = 1.0
  let mut sum = 1.0
  for i = 1; i <= 10; i = i + 1 {
    term = term * (r / i.to_double())
    sum = sum + term
  }
  let mut pow2 = 1.0
  if k >= 0 {
    for _i = 0; _i < k; _i = _i + 1 {
      pow2 = pow2 * 2.0
    }
  } else {
    for _i = 0; _i < -k; _i = _i + 1 {
      pow2 = pow2 * 0.5
    }
  }
  sum * pow2
}

pub fn pow_int(base : Double, exp_n : Int) -> Double {
  let mut res = 1.0
  let mut b = base
  let mut e = exp_n
  while e > 0 {
    if (e & 1) == 1 {
      res = res * b
    }
    b = b * b
    e = e >> 1
  }
  res
}

pub struct Onb {
  t : Vec3
  b : Vec3
  n : Vec3
}

pub fn Onb::from_normal(n : Vec3) -> Onb {
  let sign = if n.z >= 0.0 { 1.0 } else { -1.0 }
  let a = -1.0 / (sign + n.z)
  let b_val = n.x * n.y * a
  let t = Vec3::new(1.0 + sign * n.x * n.x * a, sign * b_val, -sign * n.x)
  let b = Vec3::new(b_val, sign + n.y * n.y * a, -n.y)
  { t, b, n }
}

pub fn Onb::to_world(self : Onb, lv : Vec3) -> Vec3 {
  self.t.scale(lv.x).add(self.b.scale(lv.y)).add(self.n.scale(lv.z))
}

pub struct Pcg32 {
  mut state : UInt64
  inc : UInt64
}

pub fn Pcg32::new(seed : UInt64, seq : UInt64) -> Pcg32 {
  let rng : Pcg32 = { state: 0UL, inc: (seq << 1) | 1UL }
  ignore(rng.next_u32())
  rng.state = rng.state + seed
  ignore(rng.next_u32())
  rng
}

pub fn Pcg32::next_u32(self : Pcg32) -> UInt {
  let old = self.state
  self.state = old * 6364136223846793005UL + self.inc
  let xorshifted = (((old >> 18) ^ old) >> 27).to_uint()
  let rot = (old >> 59).to_int() & 31
  let inv_rot = (32 - rot) & 31
  (xorshifted >> rot) | (xorshifted << inv_rot)
}

pub fn Pcg32::next_f64(self : Pcg32) -> Double {
  let v = self.next_u32() >> 8
  v.to_double() * (1.0 / 16777216.0)
}

pub fn aces_tonemap(c : Vec3) -> Vec3 {
  let map = fn(x : Double) -> Double {
    let num = x * (2.51 * x + 0.03)
    let den = x * (2.43 * x + 0.59) + 0.14
    clamp_d(num / den, 0.0, 1.0)
  }
  Vec3::new(map(c.x), map(c.y), map(c.z))
}
