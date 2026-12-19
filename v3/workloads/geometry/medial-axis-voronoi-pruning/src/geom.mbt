pub struct Vec2 {
  x : Double
  y : Double
}

pub fn Vec2::new(x : Double, y : Double) -> Vec2 {
  { x, y }
}

pub fn Vec2::sub(self : Vec2, o : Vec2) -> Vec2 {
  { x: self.x - o.x, y: self.y - o.y }
}

pub fn Vec2::dist(self : Vec2, o : Vec2) -> Double {
  let dx = self.x - o.x
  let dy = self.y - o.y
  (dx * dx + dy * dy).sqrt()
}

pub struct Vec3 {
  x : Double
  y : Double
  z : Double
}

pub fn Vec3::new(x : Double, y : Double, z : Double) -> Vec3 {
  { x, y, z }
}

pub fn Vec3::sub(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x - o.x, y: self.y - o.y, z: self.z - o.z }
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

pub fn Vec3::dist(self : Vec3, o : Vec3) -> Double {
  let dx = self.x - o.x
  let dy = self.y - o.y
  let dz = self.z - o.z
  (dx * dx + dy * dy + dz * dz).sqrt()
}

pub fn orient2d(a : Vec2, b : Vec2, c : Vec2) -> Double {
  (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
}

pub fn circumcircle2d(a : Vec2, b : Vec2, c : Vec2) -> (Vec2, Double) {
  let d = 2.0 *
    (a.x * (b.y - c.y) + b.x * (c.y - a.y) + c.x * (a.y - b.y))
  if d.abs() < 1.0e-14 {
    return (a, 1.0e18)
  }
  let a2 = a.x * a.x + a.y * a.y
  let b2 = b.x * b.x + b.y * b.y
  let c2 = c.x * c.x + c.y * c.y
  let ux = (a2 * (b.y - c.y) + b2 * (c.y - a.y) + c2 * (a.y - b.y)) / d
  let uy = (a2 * (c.x - b.x) + b2 * (a.x - c.x) + c2 * (b.x - a.x)) / d
  let center = Vec2::new(ux, uy)
  (center, center.dist(a))
}

pub fn point_in_polygon(p : Vec2, poly : Array[Vec2]) -> Bool {
  let n = poly.length()
  let mut inside = false
  let mut j = n - 1
  for i = 0; i < n; i = i + 1 {
    let pi = poly[i]
    let pj = poly[j]
    if (pi.y > p.y) != (pj.y > p.y) {
      let x_int = (pj.x - pi.x) * (p.y - pi.y) / (pj.y - pi.y) + pi.x
      if p.x < x_int {
        inside = !inside
      }
    }
    j = i
  }
  inside
}

fn det3(
  a0 : Double, a1 : Double, a2 : Double,
  b0 : Double, b1 : Double, b2 : Double,
  c0 : Double, c1 : Double, c2 : Double,
) -> Double {
  a0 * (b1 * c2 - b2 * c1) -
  a1 * (b0 * c2 - b2 * c0) +
  a2 * (b0 * c1 - b1 * c0)
}

pub fn orient3d(a : Vec3, b : Vec3, c : Vec3, d : Vec3) -> Double {
  let ad = a.sub(d)
  let bd = b.sub(d)
  let cd = c.sub(d)
  det3(ad.x, ad.y, ad.z, bd.x, bd.y, bd.z, cd.x, cd.y, cd.z)
}

pub fn circumsphere3d(
  a : Vec3,
  b : Vec3,
  c : Vec3,
  d : Vec3,
) -> (Vec3, Double, Bool) {
  let u = b.sub(a)
  let v = c.sub(a)
  let w = d.sub(a)
  let denom = 2.0 * det3(u.x, u.y, u.z, v.x, v.y, v.z, w.x, w.y, w.z)
  if denom.abs() < 1.0e-12 {
    return (a, 1.0e18, false)
  }
  let u2 = u.dot(u)
  let v2 = v.dot(v)
  let w2 = w.dot(w)
  let vxw = v.cross(w)
  let wxu = w.cross(u)
  let uxv = u.cross(v)
  let dx = (u2 * vxw.x + v2 * wxu.x + w2 * uxv.x) / denom
  let dy = (u2 * vxw.y + v2 * wxu.y + w2 * uxv.y) / denom
  let dz = (u2 * vxw.z + v2 * wxu.z + w2 * uxv.z) / denom
  let center = Vec3::new(a.x + dx, a.y + dy, a.z + dz)
  let r = (dx * dx + dy * dy + dz * dz).sqrt()
  (center, r, true)
}

pub fn insphere3d(
  a : Vec3,
  b : Vec3,
  c : Vec3,
  d : Vec3,
  e : Vec3,
) -> Double {
  let (center, r, ok) = circumsphere3d(a, b, c, d)
  if !ok {
    return -1.0
  }
  let dist = center.dist(e)
  r - dist
}
