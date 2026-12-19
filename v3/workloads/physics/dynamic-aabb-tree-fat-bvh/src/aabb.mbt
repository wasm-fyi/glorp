// ============================================================================
// 3D Vector & Axis-Aligned Bounding Box (Fat AABB + Ray-Slab Intersection)
// ============================================================================

pub struct Vec3 {
  x : Double
  y : Double
  z : Double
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

pub struct Aabb {
  min : Vec3
  max : Vec3
}

pub fn Aabb::new(min : Vec3, max : Vec3) -> Aabb {
  { min, max }
}

pub fn Aabb::from_center_half(c : Vec3, h : Vec3) -> Aabb {
  { min: c.sub(h), max: c.add(h) }
}

pub fn Aabb::surface_area(self : Aabb) -> Double {
  let dx = self.max.x - self.min.x
  let dy = self.max.y - self.min.y
  let dz = self.max.z - self.min.z
  2.0 * (dx * dy + dy * dz + dz * dx)
}

pub fn Aabb::union(self : Aabb, o : Aabb) -> Aabb {
  {
    min: {
      x: min_d(self.min.x, o.min.x),
      y: min_d(self.min.y, o.min.y),
      z: min_d(self.min.z, o.min.z),
    },
    max: {
      x: max_d(self.max.x, o.max.x),
      y: max_d(self.max.y, o.max.y),
      z: max_d(self.max.z, o.max.z),
    },
  }
}

pub fn Aabb::contains(self : Aabb, o : Aabb) -> Bool {
  self.min.x <= o.min.x &&
  self.min.y <= o.min.y &&
  self.min.z <= o.min.z &&
  self.max.x >= o.max.x &&
  self.max.y >= o.max.y &&
  self.max.z >= o.max.z
}

pub fn Aabb::overlaps(self : Aabb, o : Aabb) -> Bool {
  self.min.x <= o.max.x &&
  self.max.x >= o.min.x &&
  self.min.y <= o.max.y &&
  self.max.y >= o.min.y &&
  self.min.z <= o.max.z &&
  self.max.z >= o.min.z
}

pub fn Aabb::fatten(
  self : Aabb,
  margin : Double,
  displacement : Vec3,
  disp_mult : Double,
) -> Aabb {
  let mut min_x = self.min.x - margin
  let mut min_y = self.min.y - margin
  let mut min_z = self.min.z - margin
  let mut max_x = self.max.x + margin
  let mut max_y = self.max.y + margin
  let mut max_z = self.max.z + margin
  let dx = displacement.x * disp_mult
  let dy = displacement.y * disp_mult
  let dz = displacement.z * disp_mult
  if dx < 0.0 {
    min_x = min_x + dx
  } else {
    max_x = max_x + dx
  }
  if dy < 0.0 {
    min_y = min_y + dy
  } else {
    max_y = max_y + dy
  }
  if dz < 0.0 {
    min_z = min_z + dz
  } else {
    max_z = max_z + dz
  }
  { min: { x: min_x, y: min_y, z: min_z }, max: { x: max_x, y: max_y, z: max_z } }
}

pub fn Aabb::ray_hit(
  self : Aabb,
  orig : Vec3,
  inv_dir : Vec3,
  max_t : Double,
) -> Double? {
  let t1x = (self.min.x - orig.x) * inv_dir.x
  let t2x = (self.max.x - orig.x) * inv_dir.x
  let mut tmin = min_d(t1x, t2x)
  let mut tmax = max_d(t1x, t2x)

  let t1y = (self.min.y - orig.y) * inv_dir.y
  let t2y = (self.max.y - orig.y) * inv_dir.y
  tmin = max_d(tmin, min_d(t1y, t2y))
  tmax = min_d(tmax, max_d(t1y, t2y))

  let t1z = (self.min.z - orig.z) * inv_dir.z
  let t2z = (self.max.z - orig.z) * inv_dir.z
  tmin = max_d(tmin, min_d(t1z, t2z))
  tmax = min_d(tmax, max_d(t1z, t2z))

  if tmax >= max_d(0.0, tmin) && tmin <= max_t {
    Some(max_d(0.0, tmin))
  } else {
    None
  }
}
