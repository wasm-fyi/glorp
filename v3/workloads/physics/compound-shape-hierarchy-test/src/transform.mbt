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

pub fn clamp_d(x : Double, lo : Double, hi : Double) -> Double {
  if x < lo { lo } else if x > hi { hi } else { x }
}

pub struct Quat {
  x : Double
  y : Double
  z : Double
  w : Double
}

pub fn Quat::identity() -> Quat {
  { x: 0.0, y: 0.0, z: 0.0, w: 1.0 }
}

pub fn Quat::from_axis_angle(axis : Vec3, angle : Double) -> Quat {
  let n = axis.normalized()
  let half = 0.5 * angle
  let s = @math.sin(half)
  { x: n.x * s, y: n.y * s, z: n.z * s, w: @math.cos(half) }
}

pub fn Quat::mul(self : Quat, o : Quat) -> Quat {
  {
    x: self.w * o.x + self.x * o.w + self.y * o.z - self.z * o.y,
    y: self.w * o.y - self.x * o.z + self.y * o.w + self.z * o.x,
    z: self.w * o.z + self.x * o.y - self.y * o.x + self.z * o.w,
    w: self.w * o.w - self.x * o.x - self.y * o.y - self.z * o.z,
  }
}

pub fn Quat::conjugate(self : Quat) -> Quat {
  { x: -self.x, y: -self.y, z: -self.z, w: self.w }
}

pub fn Quat::rotate_vec(self : Quat, v : Vec3) -> Vec3 {
  let qv = Vec3::new(self.x, self.y, self.z)
  let t = qv.cross(v).scale(2.0)
  v.add(t.scale(self.w)).add(qv.cross(t))
}

pub struct RigidTransform {
  pos : Vec3
  rot : Quat
}

pub fn RigidTransform::identity() -> RigidTransform {
  { pos: Vec3::zero(), rot: Quat::identity() }
}

pub fn RigidTransform::new(pos : Vec3, rot : Quat) -> RigidTransform {
  { pos, rot }
}

pub fn RigidTransform::compose(self : RigidTransform, child : RigidTransform) -> RigidTransform {
  {
    pos: self.pos.add(self.rot.rotate_vec(child.pos)),
    rot: self.rot.mul(child.rot),
  }
}

pub fn RigidTransform::transform_point(self : RigidTransform, p : Vec3) -> Vec3 {
  self.pos.add(self.rot.rotate_vec(p))
}

pub fn RigidTransform::inv_transform_point(self : RigidTransform, p : Vec3) -> Vec3 {
  self.rot.conjugate().rotate_vec(p.sub(self.pos))
}

pub fn RigidTransform::inv_transform_dir(self : RigidTransform, d : Vec3) -> Vec3 {
  self.rot.conjugate().rotate_vec(d)
}

pub fn RigidTransform::transform_dir(self : RigidTransform, d : Vec3) -> Vec3 {
  self.rot.rotate_vec(d)
}

pub struct Aabb {
  min : Vec3
  max : Vec3
}

pub fn Aabb::empty() -> Aabb {
  let inf = 1.0e30
  { min: Vec3::new(inf, inf, inf), max: Vec3::new(-inf, -inf, -inf) }
}

pub fn Aabb::new(min : Vec3, max : Vec3) -> Aabb {
  { min, max }
}

pub fn Aabb::merge(self : Aabb, o : Aabb) -> Aabb {
  {
    min: Vec3::new(min_d(self.min.x, o.min.x), min_d(self.min.y, o.min.y), min_d(self.min.z, o.min.z)),
    max: Vec3::new(max_d(self.max.x, o.max.x), max_d(self.max.y, o.max.y), max_d(self.max.z, o.max.z)),
  }
}

pub fn Aabb::overlaps(self : Aabb, o : Aabb) -> Bool {
  self.min.x <= o.max.x &&
  self.max.x >= o.min.x &&
  self.min.y <= o.max.y &&
  self.max.y >= o.min.y &&
  self.min.z <= o.max.z &&
  self.max.z >= o.min.z
}

pub fn Aabb::dist2_to_point(self : Aabb, p : Vec3) -> Double {
  let dx = if p.x < self.min.x { self.min.x - p.x } else if p.x > self.max.x { p.x - self.max.x } else { 0.0 }
  let dy = if p.y < self.min.y { self.min.y - p.y } else if p.y > self.max.y { p.y - self.max.y } else { 0.0 }
  let dz = if p.z < self.min.z { self.min.z - p.z } else if p.z > self.max.z { p.z - self.max.z } else { 0.0 }
  dx * dx + dy * dy + dz * dz
}

pub fn Aabb::transform(self : Aabb, xf : RigidTransform) -> Aabb {
  let center = self.min.add(self.max).scale(0.5)
  let ext = self.max.sub(self.min).scale(0.5)
  let wc = xf.transform_point(center)
  // Rotation matrix columns
  let c0 = xf.rot.rotate_vec(Vec3::new(1.0, 0.0, 0.0))
  let c1 = xf.rot.rotate_vec(Vec3::new(0.0, 1.0, 0.0))
  let c2 = xf.rot.rotate_vec(Vec3::new(0.0, 0.0, 1.0))
  let wx = abs_d(c0.x) * ext.x + abs_d(c1.x) * ext.y + abs_d(c2.x) * ext.z
  let wy = abs_d(c0.y) * ext.x + abs_d(c1.y) * ext.y + abs_d(c2.y) * ext.z
  let wz = abs_d(c0.z) * ext.x + abs_d(c1.z) * ext.y + abs_d(c2.z) * ext.z
  let w_ext = Vec3::new(wx, wy, wz)
  { min: wc.sub(w_ext), max: wc.add(w_ext) }
}
