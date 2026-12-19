pub struct Vec3 {
  x : Double
  y : Double
  z : Double
}

pub fn Vec3::new(x : Double, y : Double, z : Double) -> Vec3 {
  { x, y, z }
}

pub fn Vec3::zero() -> Vec3 {
  { x: 0.0, y: 0.0, z: 0.0 }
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
  self.dot(self)
}

pub fn Vec3::norm(self : Vec3) -> Double {
  self.norm2().sqrt()
}

pub fn Vec3::dist2(self : Vec3, o : Vec3) -> Double {
  self.sub(o).norm2()
}

pub fn Vec3::normalize(self : Vec3) -> Vec3 {
  let n = self.norm()
  if n < 1.0e-15 {
    Vec3::new(0.0, 0.0, 1.0)
  } else {
    self.scale(1.0 / n)
  }
}

/// Triangle mean-ratio quality in [0, 1] (1.0 = equilateral)
pub fn triangle_quality(a : Vec3, b : Vec3, c : Vec3) -> Double {
  let ab = b.sub(a)
  let bc = c.sub(b)
  let ca = a.sub(c)
  let area2 = ab.cross(c.sub(a)).norm() // 2 * Area
  let l2_sum = ab.norm2() + bc.norm2() + ca.norm2()
  if l2_sum < 1.0e-16 {
    0.0
  } else {
    // 4 * sqrt(3) * Area / (l1^2 + l2^2 + l3^2) = 2 * sqrt(3) * area2 / l2_sum
    (3.4641016151377544 * area2) / l2_sum
  }
}

/// Exact closest point on triangle (a, b, c) to query point p (Ericson's Voronoi region test)
pub fn closest_point_on_triangle(
  p : Vec3,
  a : Vec3,
  b : Vec3,
  c : Vec3,
) -> Vec3 {
  let ab = b.sub(a)
  let ac = c.sub(a)
  let ap = p.sub(a)

  let d1 = ab.dot(ap)
  let d2 = ac.dot(ap)
  if d1 <= 0.0 && d2 <= 0.0 {
    return a
  }

  let bp = p.sub(b)
  let d3 = ab.dot(bp)
  let d4 = ac.dot(bp)
  if d3 >= 0.0 && d4 <= d3 {
    return b
  }

  let vc = d1 * d4 - d3 * d2
  if vc <= 0.0 && d1 >= 0.0 && d3 <= 0.0 {
    let v = d1 / (d1 - d3)
    return a.add(ab.scale(v))
  }

  let cp = p.sub(c)
  let d5 = ab.dot(cp)
  let d6 = ac.dot(cp)
  if d6 >= 0.0 && d5 <= d6 {
    return c
  }

  let vb = d5 * d2 - d1 * d6
  if vb <= 0.0 && d2 >= 0.0 && d6 <= 0.0 {
    let w = d2 / (d2 - d6)
    return a.add(ac.scale(w))
  }

  let va = d3 * d6 - d5 * d4
  if va <= 0.0 && (d4 - d3) >= 0.0 && (d5 - d6) >= 0.0 {
    let w = (d4 - d3) / ((d4 - d3) + (d5 - d6))
    return b.add(c.sub(b).scale(w))
  }

  let denom = 1.0 / (va + vb + vc)
  let v = vb * denom
  let w = vc * denom
  a.add(ab.scale(v)).add(ac.scale(w))
}
