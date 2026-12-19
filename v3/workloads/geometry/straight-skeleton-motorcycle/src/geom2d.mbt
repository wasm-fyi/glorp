pub struct Vec2 {
  x : Double
  y : Double
}

pub fn vec2(x : Double, y : Double) -> Vec2 {
  { x, y }
}

pub fn Vec2::add(self : Vec2, o : Vec2) -> Vec2 {
  { x: self.x + o.x, y: self.y + o.y }
}

pub fn Vec2::sub(self : Vec2, o : Vec2) -> Vec2 {
  { x: self.x - o.x, y: self.y - o.y }
}

pub fn Vec2::scale(self : Vec2, s : Double) -> Vec2 {
  { x: self.x * s, y: self.y * s }
}

pub fn Vec2::dot(self : Vec2, o : Vec2) -> Double {
  self.x * o.x + self.y * o.y
}

pub fn Vec2::cross(self : Vec2, o : Vec2) -> Double {
  self.x * o.y - self.y * o.x
}

pub fn Vec2::len2(self : Vec2) -> Double {
  self.x * self.x + self.y * self.y
}

pub fn Vec2::len(self : Vec2) -> Double {
  self.len2().sqrt()
}

pub fn Vec2::norm(self : Vec2) -> Vec2 {
  let l = self.len()
  if l < 1.0e-15 {
    { x: 0.0, y: 0.0 }
  } else {
    { x: self.x / l, y: self.y / l }
  }
}

pub fn inward_normal(dir : Vec2) -> Vec2 {
  { x: -dir.y, y: dir.x }
}

pub fn compute_bisector(d0 : Vec2, d1 : Vec2) -> (Vec2, Bool) {
  let n0 = inward_normal(d0)
  let n1 = inward_normal(d1)
  let det = n0.cross(n1)
  let is_reflex = det < -1.0e-10
  if det.abs() < 1.0e-10 {
    return (n0, false)
  }
  let bx = (n1.y - n0.y) / det
  let by = (n0.x - n1.x) / det
  let mut b = vec2(bx, by)
  // Clamp extreme near-180 reflex spike speed safely
  let blen = b.len()
  if blen > 25.0 {
    b = b.scale(25.0 / blen)
  }
  (b, is_reflex)
}

/// Ray-ray intersection: p + t*u = q + s*v. Returns Some((t, s)) if non-parallel.
pub fn intersect_rays(
  p : Vec2,
  u : Vec2,
  q : Vec2,
  v : Vec2,
) -> (Double, Double)? {
  let det = u.cross(v)
  if det.abs() < 1.0e-12 {
    return None
  }
  let w = q.sub(p)
  let t = w.cross(v) / det
  let s = w.cross(u) / det
  Some((t, s))
}

/// Ray p + t*u vs segment [a, b]. Returns Some((t, alpha)) with alpha in [0, 1].
pub fn intersect_ray_segment(
  p : Vec2,
  u : Vec2,
  a : Vec2,
  b : Vec2,
) -> (Double, Double)? {
  let seg = b.sub(a)
  match intersect_rays(p, u, a, seg) {
    Some((t, alpha)) =>
      if t > 1.0e-8 && alpha >= -1.0e-9 && alpha <= 1.0 + 1.0e-9 {
        Some((t, alpha))
      } else {
        None
      }
    None => None
  }
}
