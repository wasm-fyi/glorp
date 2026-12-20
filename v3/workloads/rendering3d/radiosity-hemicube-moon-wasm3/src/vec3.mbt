// 3D vector, orthonormal tangent basis, and RGB radiosity spectrum algebra.

const PI : Double = 3.14159265358979323846

priv struct Vec3 {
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

fn Vec3::add(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x + o.x, y: self.y + o.y, z: self.z + o.z }
}

fn Vec3::sub(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x - o.x, y: self.y - o.y, z: self.z - o.z }
}

fn Vec3::scale(self : Vec3, s : Double) -> Vec3 {
  { x: self.x * s, y: self.y * s, z: self.z * s }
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

fn Vec3::len_sq(self : Vec3) -> Double {
  self.x * self.x + self.y * self.y + self.z * self.z
}

fn Vec3::len(self : Vec3) -> Double {
  let l2 = self.len_sq()
  if l2 <= 0.0 {
    0.0
  } else {
    l2.sqrt()
  }
}

fn Vec3::normalize(self : Vec3) -> Vec3 {
  let l = self.len()
  if l <= 1.0e-12 {
    { x: 0.0, y: 0.0, z: 1.0 }
  } else {
    let inv = 1.0 / l
    { x: self.x * inv, y: self.y * inv, z: self.z * inv }
  }
}

fn Vec3::lerp(self : Vec3, o : Vec3, t : Double) -> Vec3 {
  {
    x: self.x + (o.x - self.x) * t,
    y: self.y + (o.y - self.y) * t,
    z: self.z + (o.z - self.z) * t,
  }
}

/// Build an orthonormal tangent frame (tangent, bitangent) perpendicular to unit normal `n`.
fn make_tangent_basis(n : Vec3) -> (Vec3, Vec3) {
  let up = if n.y.abs() < 0.9 {
    Vec3::new(0.0, 1.0, 0.0)
  } else {
    Vec3::new(1.0, 0.0, 0.0)
  }
  let tangent = up.cross(n).normalize()
  let bitangent = n.cross(tangent).normalize()
  (tangent, bitangent)
}

priv struct Rgb {
  r : Double
  g : Double
  b : Double
}

fn Rgb::new(r : Double, g : Double, b : Double) -> Rgb {
  { r, g, b }
}

fn Rgb::zero() -> Rgb {
  { r: 0.0, g: 0.0, b: 0.0 }
}

fn Rgb::add(self : Rgb, o : Rgb) -> Rgb {
  { r: self.r + o.r, g: self.g + o.g, b: self.b + o.b }
}

fn Rgb::mul(self : Rgb, o : Rgb) -> Rgb {
  { r: self.r * o.r, g: self.g * o.g, b: self.b * o.b }
}

fn Rgb::scale(self : Rgb, s : Double) -> Rgb {
  { r: self.r * s, g: self.g * s, b: self.b * s }
}

fn Rgb::sum(self : Rgb) -> Double {
  self.r + self.g + self.b
}

fn Rgb::luminance(self : Rgb) -> Double {
  0.2126 * self.r + 0.7152 * self.g + 0.0722 * self.b
}

fn clamp_d(v : Double, lo : Double, hi : Double) -> Double {
  if v < lo {
    lo
  } else if v > hi {
    hi
  } else {
    v
  }
}

fn min_i(a : Int, b : Int) -> Int {
  if a < b {
    a
  } else {
    b
  }
}

fn max_i(a : Int, b : Int) -> Int {
  if a > b {
    a
  } else {
    b
  }
}
