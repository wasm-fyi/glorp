// ============================================================================
// 6D Spatial Algebra (Featherstone Plucker Coordinates & 6x6 Spatial Tensors)
// ============================================================================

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

pub fn Vec3::neg(self : Vec3) -> Vec3 {
  { x: -self.x, y: -self.y, z: -self.z }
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

pub fn Mat3::rot_x(q : Double) -> Mat3 {
  let c = @math.cos(q)
  let s = @math.sin(q)
  // Plucker coordinate frame rotation (E = R_x(q)^T = [1,0,0; 0,c,s; 0,-s,c])
  {
    m00: 1.0,
    m01: 0.0,
    m02: 0.0,
    m10: 0.0,
    m11: c,
    m12: s,
    m20: 0.0,
    m21: -s,
    m22: c,
  }
}

pub fn Mat3::rot_y(q : Double) -> Mat3 {
  let c = @math.cos(q)
  let s = @math.sin(q)
  {
    m00: c,
    m01: 0.0,
    m02: -s,
    m10: 0.0,
    m11: 1.0,
    m12: 0.0,
    m20: s,
    m21: 0.0,
    m22: c,
  }
}

pub fn Mat3::rot_z(q : Double) -> Mat3 {
  let c = @math.cos(q)
  let s = @math.sin(q)
  {
    m00: c,
    m01: s,
    m02: 0.0,
    m10: -s,
    m11: c,
    m12: 0.0,
    m20: 0.0,
    m21: 0.0,
    m22: 1.0,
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

pub fn Mat3::mul_vec(self : Mat3, v : Vec3) -> Vec3 {
  {
    x: self.m00 * v.x + self.m01 * v.y + self.m02 * v.z,
    y: self.m10 * v.x + self.m11 * v.y + self.m12 * v.z,
    z: self.m20 * v.x + self.m21 * v.y + self.m22 * v.z,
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

// 6D spatial vector (top 3 = angular/torque, bottom 3 = linear/force)
pub struct Vec6 {
  w : Vec3
  v : Vec3
}

pub fn Vec6::zero() -> Vec6 {
  { w: Vec3::zero(), v: Vec3::zero() }
}

pub fn Vec6::new(w : Vec3, v : Vec3) -> Vec6 {
  { w, v }
}

pub fn Vec6::add(self : Vec6, o : Vec6) -> Vec6 {
  { w: self.w.add(o.w), v: self.v.add(o.v) }
}

pub fn Vec6::sub(self : Vec6, o : Vec6) -> Vec6 {
  { w: self.w.sub(o.w), v: self.v.sub(o.v) }
}

pub fn Vec6::scale(self : Vec6, s : Double) -> Vec6 {
  { w: self.w.scale(s), v: self.v.scale(s) }
}

pub fn Vec6::dot(self : Vec6, o : Vec6) -> Double {
  self.w.dot(o.w) + self.v.dot(o.v)
}

// Spatial motion cross product: v1 x v2 = [w1 x w2; w1 x v2 + v1 x w2]
pub fn Vec6::cross_motion(self : Vec6, o : Vec6) -> Vec6 {
  { w: self.w.cross(o.w), v: self.w.cross(o.v).add(self.v.cross(o.w)) }
}

// Spatial force cross product: v x* f = [w x n + v x f_lin; w x f_lin]
pub fn Vec6::cross_force(self : Vec6, f : Vec6) -> Vec6 {
  { w: self.w.cross(f.w).add(self.v.cross(f.v)), v: self.w.cross(f.v) }
}

// Plucker spatial transform X = [E, 0; -E r_x, E]
pub struct XTransform {
  e : Mat3
  r : Vec3
}

pub fn XTransform::identity() -> XTransform {
  { e: Mat3::identity(), r: Vec3::zero() }
}

pub fn XTransform::new(e : Mat3, r : Vec3) -> XTransform {
  { e, r }
}

// Apply motion transform X * v = [E w; E (v - r x w)]
pub fn XTransform::apply_motion(self : XTransform, m : Vec6) -> Vec6 {
  { w: self.e.mul_vec(m.w), v: self.e.mul_vec(m.v.sub(self.r.cross(m.w))) }
}

// Apply dual transpose X^T * f = [E^T n + r x (E^T f_lin); E^T f_lin]
pub fn XTransform::apply_force_transpose(self : XTransform, f : Vec6) -> Vec6 {
  let et = self.e.transpose()
  let et_f = et.mul_vec(f.v)
  let et_n = et.mul_vec(f.w)
  { w: et_n.add(self.r.cross(et_f)), v: et_f }
}

// Compose X_1 * X_2 (parent->child composition)
pub fn XTransform::compose(self : XTransform, o : XTransform) -> XTransform {
  let e = self.e.mul(o.e)
  let et_r = o.e.transpose().mul_vec(self.r)
  { e, r: o.r.add(et_r) }
}

// Transform world point from link frame to parent frame: p_parent = E^T p_link + r
pub fn XTransform::point_to_parent(self : XTransform, p : Vec3) -> Vec3 {
  self.e.transpose().mul_vec(p).add(self.r)
}

// 6x6 Spatial Tensor stored as 36-element GC array in row-major order
pub struct Mat6 {
  data : Array[Double]
}

pub fn Mat6::zero() -> Mat6 {
  { data: Array::make(36, 0.0) }
}

pub fn Mat6::rigid_body(mass : Double, com : Vec3, i_com : Vec3) -> Mat6 {
  let m = Array::make(36, 0.0)
  // Upper-left 3x3: I_c + m * (c^T c I - c c^T)
  let cx = com.x
  let cy = com.y
  let cz = com.z
  let c2 = cx * cx + cy * cy + cz * cz
  m[0] = i_com.x + mass * (c2 - cx * cx)
  m[1] = -mass * cx * cy
  m[2] = -mass * cx * cz
  m[6] = m[1]
  m[7] = i_com.y + mass * (c2 - cy * cy)
  m[8] = -mass * cy * cz
  m[12] = m[2]
  m[13] = m[8]
  m[14] = i_com.z + mass * (c2 - cz * cz)

  // Upper-right 3x3: m * skew(c), Lower-left 3x3: -m * skew(c)
  m[4] = -mass * cz
  m[5] = mass * cy
  m[9] = mass * cz
  m[11] = -mass * cx
  m[15] = -mass * cy
  m[16] = mass * cx

  m[19] = mass * cz
  m[20] = -mass * cy
  m[24] = -mass * cz
  m[26] = mass * cx
  m[30] = mass * cy
  m[31] = -mass * cx

  // Lower-right 3x3: m * I
  m[21] = mass
  m[28] = mass
  m[35] = mass
  { data: m }
}

pub fn Mat6::clone(self : Mat6) -> Mat6 {
  let d = Array::make(36, 0.0)
  for i = 0; i < 36; i = i + 1 {
    d[i] = self.data[i]
  }
  { data: d }
}

fn vec6_comp(v : Vec6, idx : Int) -> Double {
  match idx {
    0 => v.w.x
    1 => v.w.y
    2 => v.w.z
    3 => v.v.x
    4 => v.v.y
    _ => v.v.z
  }
}

fn vec6_from_arr(a : Array[Double]) -> Vec6 {
  {
    w: { x: a[0], y: a[1], z: a[2] },
    v: { x: a[3], y: a[4], z: a[5] },
  }
}

pub fn Mat6::mul_vec(self : Mat6, v : Vec6) -> Vec6 {
  let d = self.data
  let out = Array::make(6, 0.0)
  for r = 0; r < 6; r = r + 1 {
    let base = r * 6
    out[r] = d[base] * v.w.x +
      d[base + 1] * v.w.y +
      d[base + 2] * v.w.z +
      d[base + 3] * v.v.x +
      d[base + 4] * v.v.y +
      d[base + 5] * v.v.z
  }
  vec6_from_arr(out)
}

pub fn Mat6::add_inplace(self : Mat6, o : Mat6) -> Unit {
  for i = 0; i < 36; i = i + 1 {
    self.data[i] = self.data[i] + o.data[i]
  }
}

// Compute I - (U * U^T) / D
pub fn Mat6::rank1_downdate(self : Mat6, u : Vec6, d_val : Double) -> Mat6 {
  let inv_d = 1.0 / d_val
  let out = Array::make(36, 0.0)
  for r = 0; r < 6; r = r + 1 {
    let ur = vec6_comp(u, r) * inv_d
    let base = r * 6
    for c = 0; c < 6; c = c + 1 {
      out[base + c] = self.data[base + c] - ur * vec6_comp(u, c)
    }
  }
  { data: out }
}

// Transform articulated inertia back to parent: X^T * I_a * X
// Computed column-by-column using Plucker X and X^T
pub fn Mat6::transform_to_parent(self : Mat6, x : XTransform) -> Mat6 {
  let out = Array::make(36, 0.0)
  for col = 0; col < 6; col = col + 1 {
    let e_col = match col {
      0 => Vec6::new(Vec3::new(1.0, 0.0, 0.0), Vec3::zero())
      1 => Vec6::new(Vec3::new(0.0, 1.0, 0.0), Vec3::zero())
      2 => Vec6::new(Vec3::new(0.0, 0.0, 1.0), Vec3::zero())
      3 => Vec6::new(Vec3::zero(), Vec3::new(1.0, 0.0, 0.0))
      4 => Vec6::new(Vec3::zero(), Vec3::new(0.0, 1.0, 0.0))
      _ => Vec6::new(Vec3::zero(), Vec3::new(0.0, 0.0, 1.0))
    }
    let xm = x.apply_motion(e_col)
    let ix = self.mul_vec(xm)
    let xtix = x.apply_force_transpose(ix)
    out[col] = xtix.w.x
    out[6 + col] = xtix.w.y
    out[12 + col] = xtix.w.z
    out[18 + col] = xtix.v.x
    out[24 + col] = xtix.v.y
    out[30 + col] = xtix.v.z
  }
  { data: out }
}
