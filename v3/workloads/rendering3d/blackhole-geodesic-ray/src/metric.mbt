// ============================================================================
// Spacetime Metric Parameters & 3D Vector Math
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

pub fn clamp_d(x : Double, lo : Double, hi : Double) -> Double {
  if x < lo {
    lo
  } else if x > hi {
    hi
  } else {
    x
  }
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
    { x: 0.0, y: 0.0, z: 1.0 }
  }
}

pub struct BlackHoleMetric {
  mass : Double          // G = c = 1 geometric mass M
  spin_a : Double        // dimensionless Kerr spin a/M in [0, 1)
  r_horizon : Double     // outer event horizon r+ = M + sqrt(M^2 - a^2)
  r_isco : Double        // prograde ISCO radius
  r_escape : Double      // asymptotic escape sphere radius
  disk_inner : Double
  disk_outer : Double
}

pub fn BlackHoleMetric::new(mass : Double, spin : Double) -> BlackHoleMetric {
  let a = clamp_d(spin, 0.0, 0.998) * mass
  let r_plus = mass + (mass * mass - a * a).sqrt()
  // Bardeen-Press-Teukolsky ISCO formula
  let chi = a / mass
  let z1 = 1.0 + @math.pow(1.0 - chi * chi, 1.0 / 3.0) * (@math.pow(1.0 + chi, 1.0 / 3.0) + @math.pow(1.0 - chi, 1.0 / 3.0))
  let z2 = (3.0 * chi * chi + z1 * z1).sqrt()
  let r_isco = mass * (3.0 + z2 - ((3.0 - z1) * (3.0 + z1 + 2.0 * z2)).sqrt())
  {
    mass,
    spin_a: a,
    r_horizon: r_plus * 1.04,
    r_isco,
    r_escape: 48.0 * mass,
    disk_inner: r_isco,
    disk_outer: 16.0 * mass,
  }
}

/// Evaluates null-geodesic spatial acceleration (Schwarzschild -3/2 * r_s * h^2 / r^5 * x
/// plus Kerr Lense-Thirring frame-dragging spin coupling around +Y axis).
pub fn BlackHoleMetric::geodesic_accel(
  self : BlackHoleMetric,
  pos : Vec3,
  vel : Vec3,
  h2 : Double,
) -> Vec3 {
  let r2 = pos.norm_sq()
  let r = r2.sqrt()
  let r5 = r2 * r2 * r + 1.0e-12
  let r_s = 2.0 * self.mass
  // Exact Schwarzschild null-orbit effective radial potential force
  let schw = pos.scale(-1.5 * r_s * h2 / r5)
  if self.spin_a <= 1.0e-9 {
    return schw
  }
  // Kerr gravitomagnetic frame-dragging acceleration along spin axis J = (0, a*M, 0)
  let j_y = self.spin_a * self.mass
  let r3 = r2 * r + 1.0e-9
  // J x v = (j_y * v.z, 0, -j_y * v.x)
  let j_cross_v = Vec3::new(j_y * vel.z, 0.0, -j_y * vel.x)
  let x_cross_v = pos.cross(vel)
  let j_dot_x = j_y * pos.y
  let lt = j_cross_v.sub(x_cross_v.scale(3.0 * j_dot_x / (r2 + 1.0e-9))).scale(2.0 / r3)
  schw.add(lt)
}
