// 3D vector algebra, deterministic hashing, and trig helpers for Catmull-Clark subdivision.

const PI : Double = 3.14159265358979323846
const TWO_PI : Double = 6.28318530717958647692

priv struct Vec3 {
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

fn Vec3::add(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x + o.x, y: self.y + o.y, z: self.z + o.z }
}

fn Vec3::sub(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x - o.x, y: self.y - o.y, z: self.z - o.z }
}

fn Vec3::scale(self : Vec3, s : Double) -> Vec3 {
  { x: self.x * s, y: self.y * s, z: self.z * s }
}

fn Vec3::lerp(self : Vec3, o : Vec3, t : Double) -> Vec3 {
  {
    x: self.x + (o.x - self.x) * t,
    y: self.y + (o.y - self.y) * t,
    z: self.z + (o.z - self.z) * t,
  }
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
  self.x * self.x + self.y * self.y + self.z * self.z
}

fn Vec3::len(self : Vec3) -> Double {
  let l2 = self.len_sq()
  if l2 <= 0.0 {
    0.0
  } else {
    l2.sqrt()
  }
}

fn Vec3::normalize(self : Vec3) -> Vec3 {
  let l = self.len()
  if l <= 1.0e-12 {
    { x: 0.0, y: 0.0, z: 1.0 }
  } else {
    let inv = 1.0 / l
    { x: self.x * inv, y: self.y * inv, z: self.z * inv }
  }
}

fn clamp_d(x : Double, lo : Double, hi : Double) -> Double {
  if x < lo { lo } else if x > hi { hi } else { x }
}

fn max_d(a : Double, b : Double) -> Double {
  if a > b { a } else { b }
}

fn min_d(a : Double, b : Double) -> Double {
  if a < b { a } else { b }
}

fn sin_d(x_in : Double) -> Double {
  let mut x = x_in
  while x > PI {
    x = x - TWO_PI
  }
  while x < -PI {
    x = x + TWO_PI
  }
  let mut s = 1.0
  if x > 0.5 * PI {
    x = PI - x
  } else if x < -0.5 * PI {
    x = -PI - x
  }
  let x2 = x * x
  let poly = 1.0 + x2 * (-1.0 / 6.0 + x2 * (1.0 / 120.0 + x2 * (-1.0 / 5040.0 + x2 * (1.0 / 362880.0 - x2 / 39916800.0))))
  s = x * poly
  s
}

fn cos_d(x_in : Double) -> Double {
  sin_d(x_in + 0.5 * PI)
}

fn fnv1a64_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn fnv1a64_vec3(h : UInt64, v : Vec3) -> UInt64 {
  let qx = clamp_d(v.x * 10000.0, -1.0e8, 1.0e8).to_int().to_uint64()
  let qy = clamp_d(v.y * 10000.0, -1.0e8, 1.0e8).to_int().to_uint64()
  let qz = clamp_d(v.z * 10000.0, -1.0e8, 1.0e8).to_int().to_uint64()
  fnv1a64_u64(fnv1a64_u64(fnv1a64_u64(h, qx), qy), qz)
}
