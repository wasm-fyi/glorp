///| 3D Euclidean vector (GC struct)
pub struct Vec3 {
  x : Double
  y : Double
  z : Double
}

///|
pub fn Vec3::new(x : Double, y : Double, z : Double) -> Vec3 {
  { x, y, z }
}

///|
pub fn Vec3::zero() -> Vec3 {
  { x: 0.0, y: 0.0, z: 0.0 }
}

///|
pub fn Vec3::add(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x + o.x, y: self.y + o.y, z: self.z + o.z }
}

///|
pub fn Vec3::sub(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x - o.x, y: self.y - o.y, z: self.z - o.z }
}

///|
pub fn Vec3::scale(self : Vec3, s : Double) -> Vec3 {
  { x: self.x * s, y: self.y * s, z: self.z * s }
}

///|
pub fn Vec3::dot(self : Vec3, o : Vec3) -> Double {
  self.x * o.x + self.y * o.y + self.z * o.z
}

///|
pub fn Vec3::cross(self : Vec3, o : Vec3) -> Vec3 {
  {
    x: self.y * o.z - self.z * o.y,
    y: self.z * o.x - self.x * o.z,
    z: self.x * o.y - self.y * o.x,
  }
}

///|
pub fn Vec3::norm2(self : Vec3) -> Double {
  self.x * self.x + self.y * self.y + self.z * self.z
}

///|
pub fn Vec3::norm(self : Vec3) -> Double {
  self.norm2().sqrt()
}

///| 3x3 Velocity gradient Jacobian (row-major: row i = grad u_i)
pub struct Mat3 {
  mut m00 : Double
  mut m01 : Double
  mut m02 : Double
  mut m10 : Double
  mut m11 : Double
  mut m12 : Double
  mut m20 : Double
  mut m21 : Double
  mut m22 : Double
}

///|
pub fn Mat3::zero() -> Mat3 {
  {
    m00: 0.0, m01: 0.0, m02: 0.0,
    m10: 0.0, m11: 0.0, m12: 0.0,
    m20: 0.0, m21: 0.0, m22: 0.0,
  }
}

///| Vortex-stretching product J * alpha
pub fn Mat3::mul_vec(self : Mat3, v : Vec3) -> Vec3 {
  {
    x: self.m00 * v.x + self.m01 * v.y + self.m02 * v.z,
    y: self.m10 * v.x + self.m11 * v.y + self.m12 * v.z,
    z: self.m20 * v.x + self.m21 * v.y + self.m22 * v.z,
  }
}

///| Vortex particle carrying Lagrangian position, vorticity strength alpha = omega * V, and core sigma
pub struct VortexParticle {
  mut pos : Vec3
  mut alpha : Vec3
  sigma : Double
}
