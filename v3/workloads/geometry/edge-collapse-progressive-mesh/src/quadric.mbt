// Garland-Heckbert 4x4 Symmetric Quadric Error Metric (QEM)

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

pub fn Vec3::cross(self : Vec3, o : Vec3) -> Vec3 {
  {
    x: self.y * o.z - self.z * o.y,
    y: self.z * o.x - self.x * o.z,
    z: self.x * o.y - self.y * o.x,
  }
}

pub fn Vec3::norm(self : Vec3) -> Double {
  (self.x * self.x + self.y * self.y + self.z * self.z).sqrt()
}

// Symmetric 4x4 matrix stored as 10 upper-triangle entries:
// [ q00 q01 q02 q03 ]
// [     q11 q12 q13 ]
// [         q22 q23 ]
// [             q33 ]
pub struct Quadric {
  q00 : Double
  q01 : Double
  q02 : Double
  q03 : Double
  q11 : Double
  q12 : Double
  q13 : Double
  q22 : Double
  q23 : Double
  q33 : Double
}

pub fn Quadric::zero() -> Quadric {
  {
    q00: 0.0,
    q01: 0.0,
    q02: 0.0,
    q03: 0.0,
    q11: 0.0,
    q12: 0.0,
    q13: 0.0,
    q22: 0.0,
    q23: 0.0,
    q33: 0.0,
  }
}

pub fn Quadric::from_plane(a : Double, b : Double, c : Double, d : Double) -> Quadric {
  {
    q00: a * a,
    q01: a * b,
    q02: a * c,
    q03: a * d,
    q11: b * b,
    q12: b * c,
    q13: b * d,
    q22: c * c,
    q23: c * d,
    q33: d * d,
  }
}

pub fn Quadric::add(self : Quadric, o : Quadric) -> Quadric {
  {
    q00: self.q00 + o.q00,
    q01: self.q01 + o.q01,
    q02: self.q02 + o.q02,
    q03: self.q03 + o.q03,
    q11: self.q11 + o.q11,
    q12: self.q12 + o.q12,
    q13: self.q13 + o.q13,
    q22: self.q22 + o.q22,
    q23: self.q23 + o.q23,
    q33: self.q33 + o.q33,
  }
}

pub fn Quadric::evaluate(self : Quadric, p : Vec3) -> Double {
  let x = p.x
  let y = p.y
  let z = p.z
  let err = self.q00 * x * x +
    2.0 * self.q01 * x * y +
    2.0 * self.q02 * x * z +
    2.0 * self.q03 * x +
    self.q11 * y * y +
    2.0 * self.q12 * y * z +
    2.0 * self.q13 * y +
    self.q22 * z * z +
    2.0 * self.q23 * z +
    self.q33
  if err < 0.0 {
    0.0
  } else {
    err
  }
}

fn det3(
  a00 : Double,
  a01 : Double,
  a02 : Double,
  a10 : Double,
  a11 : Double,
  a12 : Double,
  a20 : Double,
  a21 : Double,
  a22 : Double,
) -> Double {
  a00 * (a11 * a22 - a12 * a21) -
  a01 * (a10 * a22 - a12 * a20) +
  a02 * (a10 * a21 - a11 * a20)
}

pub fn Quadric::optimal_point(
  self : Quadric,
  p0 : Vec3,
  p1 : Vec3,
) -> (Vec3, Double) {
  let d = det3(
    self.q00,
    self.q01,
    self.q02,
    self.q01,
    self.q11,
    self.q12,
    self.q02,
    self.q12,
    self.q22,
  )
  if d.abs() > 1.0e-9 {
    let x = det3(
        -self.q03,
        self.q01,
        self.q02,
        -self.q13,
        self.q11,
        self.q12,
        -self.q23,
        self.q12,
        self.q22,
      ) /
      d
    let y = det3(
        self.q00,
        -self.q03,
        self.q02,
        self.q01,
        -self.q13,
        self.q12,
        self.q02,
        -self.q23,
        self.q22,
      ) /
      d
    let z = det3(
        self.q00,
        self.q01,
        -self.q03,
        self.q01,
        self.q11,
        -self.q13,
        self.q02,
        self.q12,
        -self.q23,
      ) /
      d
    let cand = Vec3::new(x, y, z)
    // Reject wild extrapolation far from segment
    let seg_len = p1.sub(p0).norm()
    let mid = p0.add(p1).scale(0.5)
    if cand.sub(mid).norm() <= seg_len * 2.5 + 0.05 {
      return (cand, self.evaluate(cand))
    }
  }
  let mid = p0.add(p1).scale(0.5)
  let e0 = self.evaluate(p0)
  let e1 = self.evaluate(p1)
  let em = self.evaluate(mid)
  if em <= e0 && em <= e1 {
    (mid, em)
  } else if e0 <= e1 {
    (p0, e0)
  } else {
    (p1, e1)
  }
}
