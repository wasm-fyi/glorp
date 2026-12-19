pub struct Vec3 {
  x : Double
  y : Double
  z : Double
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

pub fn Vec3::norm2(self : Vec3) -> Double {
  self.x * self.x + self.y * self.y + self.z * self.z
}

pub fn Vec3::norm(self : Vec3) -> Double {
  self.norm2().sqrt()
}

pub fn Vec3::normalized(self : Vec3) -> Vec3 {
  let n = self.norm()
  if n > 1.0e-12 {
    self.scale(1.0 / n)
  } else {
    Vec3::new(0.0, 1.0, 0.0)
  }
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

pub struct Stress2D {
  sxx : Double
  syy : Double
  sxy : Double
  principal_max : Double
}

pub fn principal_stress_2d(sxx : Double, syy : Double, sxy : Double) -> Double {
  let avg = 0.5 * (sxx + syy)
  let diff = 0.5 * (sxx - syy)
  let rad = (diff * diff + sxy * sxy).sqrt()
  avg + rad
}
