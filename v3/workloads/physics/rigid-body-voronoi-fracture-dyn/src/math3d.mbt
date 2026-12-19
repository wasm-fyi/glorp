// ============================================================================
// 3D Vector, Matrix, Quaternion, Symmetric Inertia Tensor & Deterministic PRNG
// ============================================================================

pub struct Vec3 {
  x : Double
  y : Double
  z : Double
}

pub fn abs_d(x : Double) -> Double {
  if x < 0.0 {
    -x
  } else {
    x
  }
}

pub fn min_d(a : Double, b : Double) -> Double {
  if a < b {
    a
  } else {
    b
  }
}

pub fn max_d(a : Double, b : Double) -> Double {
  if a > b {
    a
  } else {
    b
  }
}

pub fn clamp_d(x : Double, lo : Double, hi : Double) -> Double {
  if x < lo {
    lo
  } else if x > hi {
    hi
  } else {
    x
  }
}

pub fn Vec3::zero() -> Vec3 {
  { x: 0.0, y: 0.0, z: 0.0 }
}

pub fn Vec3::new(x : Double, y : Double, z : Double) -> Vec3 {
  { x, y, z }
}

pub fn Vec3::add(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x + o.x, y: self.y + o.y, z: self.z + o.z }
}

pub fn Vec3::sub(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x - o.x, y: self.y - o.y, z: self.z - o.z }
}

pub fn Vec3::scale(self : Vec3, s : Double) -> Vec3 {
  { x: self.x * s, y: self.y * s, z: self.z * s }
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

pub fn Vec3::norm_sq(self : Vec3) -> Double {
  self.x * self.x + self.y * self.y + self.z * self.z
}

pub fn Vec3::norm(self : Vec3) -> Double {
  self.norm_sq().sqrt()
}

pub fn Vec3::normalized(self : Vec3) -> Vec3 {
  let n = self.norm()
  if n > 1.0e-14 {
    self.scale(1.0 / n)
  } else {
    { x: 0.0, y: 1.0, z: 0.0 }
  }
}

pub fn Vec3::lerp(self : Vec3, o : Vec3, t : Double) -> Vec3 {
  let s = 1.0 - t
  { x: self.x * s + o.x * t, y: self.y * s + o.y * t, z: self.z * s + o.z * t }
}

pub fn Vec3::min_comp(self : Vec3, o : Vec3) -> Vec3 {
  { x: min_d(self.x, o.x), y: min_d(self.y, o.y), z: min_d(self.z, o.z) }
}

pub fn Vec3::max_comp(self : Vec3, o : Vec3) -> Vec3 {
  { x: max_d(self.x, o.x), y: max_d(self.y, o.y), z: max_d(self.z, o.z) }
}

pub struct Quat {
  w : Double
  x : Double
  y : Double
  z : Double
}

pub fn Quat::identity() -> Quat {
  { w: 1.0, x: 0.0, y: 0.0, z: 0.0 }
}

pub fn Quat::normalized(self : Quat) -> Quat {
  let n = (self.w * self.w + self.x * self.x + self.y * self.y + self.z * self.z).sqrt()
  if n > 1.0e-15 {
    let inv = 1.0 / n
    { w: self.w * inv, x: self.x * inv, y: self.y * inv, z: self.z * inv }
  } else {
    Quat::identity()
  }
}

pub fn Quat::mul(self : Quat, o : Quat) -> Quat {
  {
    w: self.w * o.w - self.x * o.x - self.y * o.y - self.z * o.z,
    x: self.w * o.x + self.x * o.w + self.y * o.z - self.z * o.y,
    y: self.w * o.y - self.x * o.z + self.y * o.w + self.z * o.x,
    z: self.w * o.z + self.x * o.y - self.y * o.x + self.z * o.w,
  }
}

pub fn Quat::integrate(self : Quat, omega : Vec3, dt : Double) -> Quat {
  let dq : Quat = {
    w: 0.0,
    x: omega.x * 0.5 * dt,
    y: omega.y * 0.5 * dt,
    z: omega.z * 0.5 * dt,
  }
  let prod = dq.mul(self)
  {
    w: self.w + prod.w,
    x: self.x + prod.x,
    y: self.y + prod.y,
    z: self.z + prod.z,
  }.normalized()
}

pub fn Quat::to_mat3(self : Quat) -> Mat3 {
  let xx = self.x * self.x
  let yy = self.y * self.y
  let zz = self.z * self.z
  let xy = self.x * self.y
  let xz = self.x * self.z
  let yz = self.y * self.z
  let wx = self.w * self.x
  let wy = self.w * self.y
  let wz = self.w * self.z
  {
    m00: 1.0 - 2.0 * (yy + zz),
    m01: 2.0 * (xy - wz),
    m02: 2.0 * (xz + wy),
    m10: 2.0 * (xy + wz),
    m11: 1.0 - 2.0 * (xx + zz),
    m12: 2.0 * (yz - wx),
    m20: 2.0 * (xz - wy),
    m21: 2.0 * (yz + wx),
    m22: 1.0 - 2.0 * (xx + yy),
  }
}

pub struct Mat3 {
  m00 : Double
  m01 : Double
  m02 : Double
  m10 : Double
  m11 : Double
  m12 : Double
  m20 : Double
  m21 : Double
  m22 : Double
}

pub fn Mat3::identity() -> Mat3 {
  {
    m00: 1.0,
    m01: 0.0,
    m02: 0.0,
    m10: 0.0,
    m11: 1.0,
    m12: 0.0,
    m20: 0.0,
    m21: 0.0,
    m22: 1.0,
  }
}

pub fn Mat3::zero() -> Mat3 {
  {
    m00: 0.0,
    m01: 0.0,
    m02: 0.0,
    m10: 0.0,
    m11: 0.0,
    m12: 0.0,
    m20: 0.0,
    m21: 0.0,
    m22: 0.0,
  }
}

pub fn Mat3::mul_vec(self : Mat3, v : Vec3) -> Vec3 {
  {
    x: self.m00 * v.x + self.m01 * v.y + self.m02 * v.z,
    y: self.m10 * v.x + self.m11 * v.y + self.m12 * v.z,
    z: self.m20 * v.x + self.m21 * v.y + self.m22 * v.z,
  }
}

pub fn Mat3::transpose(self : Mat3) -> Mat3 {
  {
    m00: self.m00,
    m01: self.m10,
    m02: self.m20,
    m10: self.m01,
    m11: self.m11,
    m12: self.m21,
    m20: self.m02,
    m21: self.m12,
    m22: self.m22,
  }
}

pub fn Mat3::mul(self : Mat3, o : Mat3) -> Mat3 {
  {
    m00: self.m00 * o.m00 + self.m01 * o.m10 + self.m02 * o.m20,
    m01: self.m00 * o.m01 + self.m01 * o.m11 + self.m02 * o.m21,
    m02: self.m00 * o.m02 + self.m01 * o.m12 + self.m02 * o.m22,
    m10: self.m10 * o.m00 + self.m11 * o.m10 + self.m12 * o.m20,
    m11: self.m10 * o.m01 + self.m11 * o.m11 + self.m12 * o.m21,
    m12: self.m10 * o.m02 + self.m11 * o.m12 + self.m12 * o.m22,
    m20: self.m20 * o.m00 + self.m21 * o.m10 + self.m22 * o.m20,
    m21: self.m20 * o.m01 + self.m21 * o.m11 + self.m22 * o.m21,
    m22: self.m20 * o.m02 + self.m21 * o.m12 + self.m22 * o.m22,
  }
}

pub fn Mat3::inverse_sym(self : Mat3) -> Mat3 {
  let c00 = self.m11 * self.m22 - self.m12 * self.m21
  let c01 = self.m12 * self.m20 - self.m10 * self.m22
  let c02 = self.m10 * self.m21 - self.m11 * self.m20
  let det = self.m00 * c00 + self.m01 * c01 + self.m02 * c02
  if abs_d(det) < 1.0e-18 {
    return Mat3::identity()
  }
  let inv = 1.0 / det
  {
    m00: c00 * inv,
    m01: (self.m02 * self.m21 - self.m01 * self.m22) * inv,
    m02: (self.m01 * self.m12 - self.m02 * self.m11) * inv,
    m10: c01 * inv,
    m11: (self.m00 * self.m22 - self.m02 * self.m20) * inv,
    m12: (self.m02 * self.m10 - self.m00 * self.m12) * inv,
    m20: c02 * inv,
    m21: (self.m01 * self.m20 - self.m00 * self.m21) * inv,
    m22: (self.m00 * self.m11 - self.m01 * self.m10) * inv,
  }
}

pub struct Aabb {
  min : Vec3
  max : Vec3
}

pub fn Aabb::overlaps(self : Aabb, o : Aabb) -> Bool {
  self.min.x <= o.max.x &&
  self.max.x >= o.min.x &&
  self.min.y <= o.max.y &&
  self.max.y >= o.min.y &&
  self.min.z <= o.max.z &&
  self.max.z >= o.min.z
}

pub struct SplitMix64 {
  mut state : UInt64
}

pub fn SplitMix64::new(seed : UInt64) -> SplitMix64 {
  { state: seed }
}

pub fn SplitMix64::next_u64(self : SplitMix64) -> UInt64 {
  self.state = self.state + 0x9e3779b97f4a7c15UL
  let mut z = self.state
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

pub fn SplitMix64::next_f01(self : SplitMix64) -> Double {
  let u = self.next_u64() >> 11
  u.to_double() * (1.0 / 9007199254740992.0)
}

pub fn SplitMix64::next_range(self : SplitMix64, lo : Double, hi : Double) -> Double {
  lo + (hi - lo) * self.next_f01()
}
