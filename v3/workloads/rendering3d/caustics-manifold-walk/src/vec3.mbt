// 3D Vector, 2x2 Matrix, Orthonormal Frame, Ray & Deterministic RNG

struct Vec3 {
  x : Double
  y : Double
  z : Double
}

fn Vec3::new(x : Double, y : Double, z : Double) -> Vec3 {
  { x, y, z }
}

fn Vec3::zero() -> Vec3 {
  { x: 0.0, y: 0.0, z: 0.0 }
}

fn Vec3::splat(v : Double) -> Vec3 {
  { x: v, y: v, z: v }
}

fn Vec3::add(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x + o.x, y: self.y + o.y, z: self.z + o.z }
}

fn Vec3::sub(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x - o.x, y: self.y - o.y, z: self.z - o.z }
}

fn Vec3::mul(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x * o.x, y: self.y * o.y, z: self.z * o.z }
}

fn Vec3::scale(self : Vec3, s : Double) -> Vec3 {
  { x: self.x * s, y: self.y * s, z: self.z * s }
}

fn Vec3::neg(self : Vec3) -> Vec3 {
  { x: -self.x, y: -self.y, z: -self.z }
}

fn Vec3::dot(self : Vec3, o : Vec3) -> Double {
  self.x * o.x + self.y * o.y + self.z * o.z
}

fn Vec3::cross(self : Vec3, o : Vec3) -> Vec3 {
  {
    x: self.y * o.z - self.z * o.y,
    y: self.z * o.x - self.x * o.z,
    z: self.x * o.y - self.y * o.x,
  }
}

fn Vec3::norm_sq(self : Vec3) -> Double {
  self.dot(self)
}

fn Vec3::norm(self : Vec3) -> Double {
  self.dot(self).sqrt()
}

fn Vec3::normalize(self : Vec3) -> Vec3 {
  let len = self.norm()
  if len > 1.0e-15 {
    self.scale(1.0 / len)
  } else {
    Vec3::new(0.0, 1.0, 0.0)
  }
}

fn Vec3::reflect(self : Vec3, n : Vec3) -> Vec3 {
  // self points toward surface (incoming dir) or away; standard reflect(wo, n) = 2(wo·n)n - wo
  // Here: incident ray dir `self` points INTO surface, returns outgoing reflected dir
  self.sub(n.scale(2.0 * self.dot(n)))
}

fn clamp_d(v : Double, lo : Double, hi : Double) -> Double {
  if v < lo {
    lo
  } else if v > hi {
    hi
  } else {
    v
  }
}

fn abs_d(v : Double) -> Double {
  if v < 0.0 {
    -v
  } else {
    v
  }
}

fn max_d(a : Double, b : Double) -> Double {
  if a > b { a } else { b }
}

fn min_d(a : Double, b : Double) -> Double {
  if a < b { a } else { b }
}

// Exact dielectric Fresnel reflectance (unpolarized)
fn fresnel_dielectric(cos_theta_i : Double, eta_i : Double, eta_t : Double) -> Double {
  let mut ci = clamp_d(cos_theta_i, -1.0, 1.0)
  let mut ei = eta_i
  let mut et = eta_t
  if ci < 0.0 {
    let tmp = ei
    ei = et
    et = tmp
    ci = -ci
  }
  let sin_t2 = (ei / et) * (ei / et) * max_d(0.0, 1.0 - ci * ci)
  if sin_t2 >= 1.0 {
    return 1.0 // Total internal reflection
  }
  let ct = (1.0 - sin_t2).sqrt()
  let rs = (ei * ci - et * ct) / (ei * ci + et * ct)
  let rp = (et * ci - ei * ct) / (et * ci + ei * ct)
  0.5 * (rs * rs + rp * rp)
}

// Snell's law refraction for incident ray direction `dir` (pointing into surface) and outward normal `n`
fn refract_ray(dir : Vec3, n : Vec3, eta_ratio : Double) -> Vec3? {
  let cos_i = -dir.dot(n)
  let k = 1.0 - eta_ratio * eta_ratio * (1.0 - cos_i * cos_i)
  if k < 0.0 {
    None
  } else {
    Some(dir.scale(eta_ratio).add(n.scale(eta_ratio * cos_i - k.sqrt())).normalize())
  }
}

// 2D vector and 2x2 matrix for Newton-Raphson manifold solver
struct Vec2 {
  x : Double
  y : Double
}

fn Vec2::new(x : Double, y : Double) -> Vec2 {
  { x, y }
}

fn Vec2::norm(self : Vec2) -> Double {
  (self.x * self.x + self.y * self.y).sqrt()
}

fn Vec2::sub(self : Vec2, o : Vec2) -> Vec2 {
  { x: self.x - o.x, y: self.y - o.y }
}

struct Mat2 {
  a00 : Double
  a01 : Double
  a10 : Double
  a11 : Double
}

fn Mat2::new(a00 : Double, a01 : Double, a10 : Double, a11 : Double) -> Mat2 {
  { a00, a01, a10, a11 }
}

fn Mat2::zero() -> Mat2 {
  { a00: 0.0, a01: 0.0, a10: 0.0, a11: 0.0 }
}

fn Mat2::det(self : Mat2) -> Double {
  self.a00 * self.a11 - self.a01 * self.a10
}

fn Mat2::sub(self : Mat2, o : Mat2) -> Mat2 {
  {
    a00: self.a00 - o.a00,
    a01: self.a01 - o.a01,
    a10: self.a10 - o.a10,
    a11: self.a11 - o.a11,
  }
}

fn Mat2::mul(self : Mat2, o : Mat2) -> Mat2 {
  {
    a00: self.a00 * o.a00 + self.a01 * o.a10,
    a01: self.a00 * o.a01 + self.a01 * o.a11,
    a10: self.a10 * o.a00 + self.a11 * o.a10,
    a11: self.a10 * o.a01 + self.a11 * o.a11,
  }
}

fn Mat2::mul_vec(self : Mat2, v : Vec2) -> Vec2 {
  {
    x: self.a00 * v.x + self.a01 * v.y,
    y: self.a10 * v.x + self.a11 * v.y,
  }
}

fn Mat2::inv(self : Mat2) -> Mat2? {
  let d = self.det()
  if abs_d(d) < 1.0e-14 {
    None
  } else {
    let inv_d = 1.0 / d
    Some({
      a00: self.a11 * inv_d,
      a01: -self.a01 * inv_d,
      a10: -self.a10 * inv_d,
      a11: self.a00 * inv_d,
    })
  }
}

// Orthonormal tangent frame (s, t, n)
struct Frame {
  s : Vec3
  t : Vec3
  n : Vec3
}

fn Frame::from_normal_and_tangent(n : Vec3, dp_du : Vec3) -> Frame {
  let n_hat = n.normalize()
  let proj = dp_du.sub(n_hat.scale(dp_du.dot(n_hat)))
  let s = if proj.norm_sq() > 1.0e-14 {
    proj.normalize()
  } else if abs_d(n_hat.x) > 0.9 {
    Vec3::new(0.0, 1.0, 0.0).cross(n_hat).normalize()
  } else {
    Vec3::new(1.0, 0.0, 0.0).cross(n_hat).normalize()
  }
  let t = n_hat.cross(s).normalize()
  { s, t, n: n_hat }
}

struct Ray {
  orig : Vec3
  dir : Vec3
}

// Deterministic SplitMix64 PRNG
struct Rng {
  mut state : UInt64
}

fn Rng::new(seed : UInt64) -> Rng {
  { state: seed }
}

fn Rng::next_u64(self : Rng) -> UInt64 {
  self.state = self.state + 0x9e3779b97f4a7c15UL
  let mut z = self.state
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn Rng::next_f64(self : Rng) -> Double {
  let bits = (self.next_u64() >> 11).to_int64().to_double()
  bits * (1.0 / 9007199254740992.0)
}
