// 3D Vector, Rigid Transform, SDF Primitives & Deterministic RNG

let pi : Double = 3.14159265358979323846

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

fn Vec3::len(self : Vec3) -> Double {
  self.dot(self).sqrt()
}

fn Vec3::normalize(self : Vec3) -> Vec3 {
  let l = self.len()
  if l > 1.0e-12 { self.scale(1.0 / l) } else { { x: 0.0, y: 1.0, z: 0.0 } }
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

fn sdf_box(p : Vec3, b : Vec3) -> Double {
  let qx = abs_d(p.x) - b.x
  let qy = abs_d(p.y) - b.y
  let qz = abs_d(p.z) - b.z
  let out = Vec3::new(max_d(qx, 0.0), max_d(qy, 0.0), max_d(qz, 0.0)).len()
  let inside = min_d(max_d(qx, max_d(qy, qz)), 0.0)
  out + inside
}

fn sdf_torus(p : Vec3, r_major : Double, r_minor : Double) -> Double {
  let qx = (p.x * p.x + p.z * p.z).sqrt() - r_major
  (qx * qx + p.y * p.y).sqrt() - r_minor
}

fn sdf_cylinder_z(p : Vec3, rad : Double, half_h : Double) -> Double {
  let d_xy = (p.x * p.x + p.y * p.y).sqrt() - rad
  let d_z = abs_d(p.z) - half_h
  min_d(max_d(d_xy, d_z), 0.0) + Vec3::new(max_d(d_xy, 0.0), max_d(d_z, 0.0), 0.0).len()
}

struct RigidTransform {
  pos : Vec3
  cos_y : Double
  sin_y : Double
  scale : Double
  inv_scale : Double
}

fn RigidTransform::new(pos : Vec3, yaw : Double, scale : Double) -> RigidTransform {
  {
    pos,
    cos_y: @math.cos(yaw),
    sin_y: @math.sin(yaw),
    scale,
    inv_scale: 1.0 / scale,
  }
}

fn RigidTransform::world_to_local_point(self : RigidTransform, p : Vec3) -> Vec3 {
  let d = p.sub(self.pos).scale(self.inv_scale)
  Vec3::new(
    d.x * self.cos_y + d.z * self.sin_y,
    d.y,
    -d.x * self.sin_y + d.z * self.cos_y,
  )
}

fn RigidTransform::world_to_local_dir(self : RigidTransform, d : Vec3) -> Vec3 {
  Vec3::new(
    d.x * self.cos_y + d.z * self.sin_y,
    d.y,
    -d.x * self.sin_y + d.z * self.cos_y,
  ).normalize()
}

fn RigidTransform::local_to_world_point(self : RigidTransform, p : Vec3) -> Vec3 {
  let rx = p.x * self.cos_y - p.z * self.sin_y
  let rz = p.x * self.sin_y + p.z * self.cos_y
  Vec3::new(rx, p.y, rz).scale(self.scale).add(self.pos)
}

fn RigidTransform::local_to_world_dir(self : RigidTransform, d : Vec3) -> Vec3 {
  Vec3::new(
    d.x * self.cos_y - d.z * self.sin_y,
    d.y,
    d.x * self.sin_y + d.z * self.cos_y,
  ).normalize()
}

fn cosine_hemisphere(n : Vec3, u1 : Double, u2 : Double) -> Vec3 {
  let r = clamp_d(u1, 0.0, 1.0).sqrt()
  let phi = 2.0 * pi * u2
  let x = r * @math.cos(phi)
  let y = r * @math.sin(phi)
  let z = max_d(0.0, 1.0 - u1).sqrt()

  let s = if n.z >= 0.0 { 1.0 } else { -1.0 }
  let a = -1.0 / (s + n.z)
  let b = n.x * n.y * a
  let t = Vec3::new(1.0 + s * n.x * n.x * a, s * b, -s * n.x)
  let b_vec = Vec3::new(b, s + n.y * n.y * a, -n.y)
  t.scale(x).add(b_vec.scale(y)).add(n.scale(z)).normalize()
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
  (self.next_u64() >> 11).to_double() * (1.0 / 9007199254740992.0)
}
