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

pub fn abs_d(a : Double) -> Double {
  if a < 0.0 { -a } else { a }
}

pub fn min_v3(a : Vec3, b : Vec3) -> Vec3 {
  { x: min_d(a.x, b.x), y: min_d(a.y, b.y), z: min_d(a.z, b.z) }
}

pub fn max_v3(a : Vec3, b : Vec3) -> Vec3 {
  { x: max_d(a.x, b.x), y: max_d(a.y, b.y), z: max_d(a.z, b.z) }
}

pub struct Aabb {
  min : Vec3
  max : Vec3
}

pub fn Aabb::empty() -> Aabb {
  let inf = 1.0e30
  { min: Vec3::new(inf, inf, inf), max: Vec3::new(-inf, -inf, -inf) }
}

pub fn Aabb::from_tri(a : Vec3, b : Vec3, c : Vec3) -> Aabb {
  {
    min: min_v3(a, min_v3(b, c)),
    max: max_v3(a, max_v3(b, c)),
  }
}

pub fn Aabb::merge(self : Aabb, o : Aabb) -> Aabb {
  { min: min_v3(self.min, o.min), max: max_v3(self.max, o.max) }
}

pub fn Aabb::expand_point(self : Aabb, p : Vec3) -> Aabb {
  { min: min_v3(self.min, p), max: max_v3(self.max, p) }
}

pub fn Aabb::overlaps(self : Aabb, o : Aabb) -> Bool {
  self.min.x <= o.max.x &&
  self.max.x >= o.min.x &&
  self.min.y <= o.max.y &&
  self.max.y >= o.min.y &&
  self.min.z <= o.max.z &&
  self.max.z >= o.min.z
}

pub fn Aabb::surface_area(self : Aabb) -> Double {
  let dx = max_d(0.0, self.max.x - self.min.x)
  let dy = max_d(0.0, self.max.y - self.min.y)
  let dz = max_d(0.0, self.max.z - self.min.z)
  2.0 * (dx * dy + dy * dz + dz * dx)
}

pub fn rotate_euler(v : Vec3, rx : Double, ry : Double, rz : Double) -> Vec3 {
  let cx = @math.cos(rx)
  let sx = @math.sin(rx)
  let y1 = v.y * cx - v.z * sx
  let z1 = v.y * sx + v.z * cx

  let cy = @math.cos(ry)
  let sy = @math.sin(ry)
  let x2 = v.x * cy + z1 * sy
  let z2 = -v.x * sy + z1 * cy

  let cz = @math.cos(rz)
  let sz = @math.sin(rz)
  Vec3::new(x2 * cz - y1 * sz, x2 * sz + y1 * cz, z2)
}
