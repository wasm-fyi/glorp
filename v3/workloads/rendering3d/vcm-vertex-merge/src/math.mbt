pub const PI : Double = 3.14159265358979323846
pub const TAU : Double = 6.28318530717958647692
pub const INV_PI : Double = 0.31830988618379067154

pub suberror VcmError {
  TotalInternalReflection
  SingularRay
  OutOfCameraBounds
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

pub fn Vec3::one() -> Vec3 {
  { x: 1.0, y: 1.0, z: 1.0 }
}

pub fn Vec3::splat(v : Double) -> Vec3 {
  { x: v, y: v, z: v }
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

pub fn Vec3::min_v(self : Vec3, o : Vec3) -> Vec3 {
  {
    x: if self.x < o.x { self.x } else { o.x },
    y: if self.y < o.y { self.y } else { o.y },
    z: if self.z < o.z { self.z } else { o.z },
  }
}

pub fn Vec3::max_v(self : Vec3, o : Vec3) -> Vec3 {
  {
    x: if self.x > o.x { self.x } else { o.x },
    y: if self.y > o.y { self.y } else { o.y },
    z: if self.z > o.z { self.z } else { o.z },
  }
}

pub fn Vec3::max_comp(self : Vec3) -> Double {
  max_d(self.x, max_d(self.y, self.z))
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

/// Pure IEEE-754 integer power (zero host imports, deterministic).
pub fn pow_int(base : Double, exp : Int) -> Double {
  let mut res = 1.0
  let mut b = base
  let mut e = exp
  while e > 0 {
    if (e & 1) == 1 {
      res = res * b
    }
    b = b * b
    e = e >> 1
  }
  res
}

/// Pure IEEE-754 k-th root via Newton's method for glossy cosine-power sampling.
pub fn root_n(x : Double, n : Int) -> Double {
  if x <= 0.0 {
    return 0.0
  }
  if x >= 1.0 {
    return 1.0
  }
  // Initial guess via repeated square roots / linear blend
  let mut y = 0.5 + 0.5 * x
  let nf = n.to_double()
  for _i = 0; _i < 10; _i = _i + 1 {
    let p = pow_int(y, n - 1)
    if p > 1.0e-18 {
      y = ((nf - 1.0) * y + x / p) / nf
    }
  }
  clamp_d(y, 0.0, 1.0)
}

/// Pure IEEE-754 deterministic sine (zero host imports, bit-exact across V8 & Wasmtime).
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
  let x11 = x9 * x2
  x - x3 / 6.0 + x5 / 120.0 - x7 / 5040.0 + x9 / 362880.0 - x11 / 39916800.0
}

pub fn cos_d(angle : Double) -> Double {
  sin_d(angle + PI * 0.5)
}

/// VCM MIS balance/power heuristic (balance heuristic = identity for Georgiev VCM recurrence).
pub fn mis_weight(pdf : Double) -> Double {
  pdf
}

/// Branchless orthonormal basis (Duff et al. 2017).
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

pub fn Onb::to_world(self : Onb, v : Vec3) -> Vec3 {
  self.t.scale(v.x).add(self.b.scale(v.y)).add(self.n.scale(v.z))
}

pub fn reflect_vec(wo : Vec3, n : Vec3) -> Vec3 {
  n.scale(2.0 * wo.dot(n)).sub(wo)
}

pub fn refract_vec(wo : Vec3, n : Vec3, eta : Double) -> Vec3 raise VcmError {
  let cos_i = wo.dot(n)
  let sin2_t = eta * eta * max_d(0.0, 1.0 - cos_i * cos_i)
  if sin2_t >= 1.0 {
    raise TotalInternalReflection
  }
  let cos_t = (1.0 - sin2_t).sqrt()
  wo.neg().scale(eta).add(n.scale(eta * cos_i - cos_t)).norm()
}

pub fn fresnel_dielectric(cos_i_in : Double, ior : Double) -> Double {
  let entering = cos_i_in > 0.0
  let mut ei = 1.0
  let mut et = ior
  let mut cos_i = abs_d(cos_i_in)
  if !entering {
    ei = ior
    et = 1.0
  }
  let sin_t = (ei / et) * max_d(0.0, 1.0 - cos_i * cos_i).sqrt()
  if sin_t >= 1.0 {
    return 1.0
  }
  let cos_t = max_d(0.0, 1.0 - sin_t * sin_t).sqrt()
  cos_i = abs_d(cos_i)
  let rs = (et * cos_i - ei * cos_t) / (et * cos_i + ei * cos_t + 1.0e-9)
  let rp = (ei * cos_i - et * cos_t) / (ei * cos_i + et * cos_t + 1.0e-9)
  clamp_d(0.5 * (rs * rs + rp * rp), 0.0, 1.0)
}

/// Deterministic PCG32 PRNG.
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

pub fn sample_cosine_hemisphere(n : Vec3, u1 : Double, u2 : Double) -> (Vec3, Double) {
  let r = u1.sqrt()
  let phi = TAU * u2
  let lx = r * cos_d(phi)
  let ly = r * sin_d(phi)
  let lz = max_d(0.0, 1.0 - u1).sqrt()
  let onb = Onb::from_normal(n)
  let d = onb.to_world(Vec3::new(lx, ly, lz)).norm()
  (d, max_d(lz * INV_PI, 1.0e-6))
}

pub fn aces_tonemap(c : Vec3) -> Vec3 {
  let map = fn(x : Double) -> Double {
    let num = x * (2.51 * x + 0.03)
    let den = x * (2.43 * x + 0.59) + 0.14
    clamp_d(num / den, 0.0, 1.0)
  }
  Vec3::new(map(c.x), map(c.y), map(c.z))
}
