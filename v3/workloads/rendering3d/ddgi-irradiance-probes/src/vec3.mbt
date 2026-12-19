// 3D Vector, Octahedral Projection, Orthonormal Basis & Deterministic RNG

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

fn Vec3::len_sq(self : Vec3) -> Double {
  self.dot(self)
}

fn Vec3::len(self : Vec3) -> Double {
  self.dot(self).sqrt()
}

fn Vec3::normalize(self : Vec3) -> Vec3 {
  let l = self.len()
  if l > 1.0e-12 {
    self.scale(1.0 / l)
  } else {
    { x: 0.0, y: 1.0, z: 0.0 }
  }
}

fn clamp_d(x : Double, lo : Double, hi : Double) -> Double {
  if x < lo { lo } else if x > hi { hi } else { x }
}

fn min_d(a : Double, b : Double) -> Double {
  if a < b { a } else { b }
}

fn max_d(a : Double, b : Double) -> Double {
  if a > b { a } else { b }
}

fn abs_d(x : Double) -> Double {
  if x < 0.0 { -x } else { x }
}

fn sign_not_zero(v : Double) -> Double {
  if v >= 0.0 { 1.0 } else { -1.0 }
}

fn Vec3::clamp01(self : Vec3) -> Vec3 {
  {
    x: clamp_d(self.x, 0.0, 1.0),
    y: clamp_d(self.y, 0.0, 1.0),
    z: clamp_d(self.z, 0.0, 1.0),
  }
}

fn Vec3::lerp(self : Vec3, o : Vec3, t : Double) -> Vec3 {
  self.scale(1.0 - t).add(o.scale(t))
}

fn Vec3::luminance(self : Vec3) -> Double {
  0.2126 * self.x + 0.7152 * self.y + 0.0722 * self.z
}

// Cigolle et al. (2014) Octahedral unit-vector encoding -> UV in [-1, 1]^2
fn oct_encode(v_in : Vec3) -> (Double, Double) {
  let v = v_in.normalize()
  let inv_l1 = 1.0 / max_d(abs_d(v.x) + abs_d(v.y) + abs_d(v.z), 1.0e-12)
  let mut px = v.x * inv_l1
  let mut py = v.y * inv_l1
  if v.z < 0.0 {
    let ox = (1.0 - abs_d(py)) * sign_not_zero(px)
    let oy = (1.0 - abs_d(px)) * sign_not_zero(py)
    px = ox
    py = oy
  }
  (px, py)
}

// Octahedral decoding from UV in [-1, 1]^2 -> normalized Vec3
fn oct_decode(ux : Double, uy : Double) -> Vec3 {
  let mut vx = ux
  let mut vy = uy
  let vz = 1.0 - abs_d(vx) - abs_d(vy)
  if vz < 0.0 {
    let ox = (1.0 - abs_d(vy)) * sign_not_zero(vx)
    let oy = (1.0 - abs_d(vx)) * sign_not_zero(vy)
    vx = ox
    vy = oy
  }
  Vec3::new(vx, vy, vz).normalize()
}

// Spherical Fibonacci / golden-angle stratified direction with random 3D rotation
fn fibonacci_sphere_dir(idx : Int, total : Int, angle_offset : Double, z_offset : Double) -> Vec3 {
  let golden_angle = 2.39996322972865332
  let t = (idx.to_double() + 0.5) / total.to_double()
  let z = clamp_d(1.0 - 2.0 * ((t + z_offset) - @math.floor(t + z_offset)), -1.0, 1.0)
  let r = max_d(0.0, 1.0 - z * z).sqrt()
  let phi = golden_angle * idx.to_double() + angle_offset
  Vec3::new(r * @math.cos(phi), r * @math.sin(phi), z).normalize()
}

struct Rng {
  mut state : UInt64
}

fn Rng::new(seed : UInt64) -> Rng {
  { state: seed ^ 0x9E3779B97F4A7C15UL }
}

fn Rng::next_u64(self : Rng) -> UInt64 {
  self.state = self.state + 0x9E3779B97F4A7C15UL
  let mut z = self.state
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

fn Rng::next_f64(self : Rng) -> Double {
  let u = (self.next_u64() >> 11).to_double()
  u * (1.0 / 9007199254740992.0)
}
