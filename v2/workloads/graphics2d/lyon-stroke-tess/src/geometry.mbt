pub struct Pt {
  x : Double
  y : Double
}

pub enum PathCmd {
  MoveTo(Pt)
  LineTo(Pt)
  QuadTo(Pt, Pt)
  CubicTo(Pt, Pt, Pt)
  Close
}

pub struct Subpath {
  pts : Array[Pt]
  closed : Bool
}

pub struct MeshBuffer {
  vertices : Array[Pt]
  indices : Array[Int]
}

pub fn MeshBuffer::new() -> MeshBuffer {
  { vertices: [], indices: [] }
}

pub fn MeshBuffer::push_vertex(self : MeshBuffer, p : Pt) -> Int {
  let idx = self.vertices.length()
  self.vertices.push(p)
  idx
}

pub fn MeshBuffer::push_tri(self : MeshBuffer, a : Int, b : Int, c : Int) -> Unit {
  self.indices.push(a)
  self.indices.push(b)
  self.indices.push(c)
}

pub fn MeshBuffer::total_area(self : MeshBuffer) -> Double {
  let mut area = 0.0
  let n = self.indices.length()
  let mut i = 0
  while i + 2 < n {
    let a = self.vertices[self.indices[i]]
    let b = self.vertices[self.indices[i + 1]]
    let c = self.vertices[self.indices[i + 2]]
    let tri = ((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)).abs() * 0.5
    area = area + tri
    i = i + 3
  }
  area
}

pub fn MeshBuffer::verify(self : MeshBuffer) -> Bool {
  let nv = self.vertices.length()
  let ni = self.indices.length()
  if ni == 0 || ni % 3 != 0 {
    return false
  }
  for i = 0; i < ni; i = i + 1 {
    let idx = self.indices[i]
    if idx < 0 || idx >= nv {
      return false
    }
  }
  true
}

pub fn dist(a : Pt, b : Pt) -> Double {
  let dx = b.x - a.x
  let dy = b.y - a.y
  (dx * dx + dy * dy).sqrt()
}

pub fn lerp_pt(a : Pt, b : Pt, t : Double) -> Pt {
  { x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t }
}

pub fn cos_approx(x_in : Double) -> Double {
  let pi = 3.14159265358979323846
  let two_pi = 6.28318530717958647692
  let mut x = x_in
  while x > pi {
    x = x - two_pi
  }
  while x < -pi {
    x = x + two_pi
  }
  let mut sign = 1.0
  if x > pi * 0.5 {
    x = pi - x
    sign = -1.0
  } else if x < -pi * 0.5 {
    x = -pi - x
    sign = -1.0
  }
  let x2 = x * x
  sign * (1.0 + x2 * (-0.5 + x2 * (0.041666666666666664 + x2 * (-0.001388888888888889 + x2 * 0.0000248015873015873))))
}

pub fn sin_approx(x : Double) -> Double {
  cos_approx(x - 1.5707963267948966)
}

pub fn atan2_approx(y : Double, x : Double) -> Double {
  let pi = 3.14159265358979323846
  if x == 0.0 && y == 0.0 {
    return 0.0
  }
  let ax = x.abs()
  let ay = y.abs()
  let a = if ax > ay { ay / ax } else { ax / ay }
  let s = a * a
  let mut r = ((-0.0464964749 * s + 0.15931422) * s - 0.327622764) * s * a + a
  if ay > ax {
    r = 1.57079637 - r
  }
  if x < 0.0 {
    r = pi - r
  }
  if y < 0.0 {
    r = -r
  }
  r
}

fn flatten_quad_rec(
  p0 : Pt,
  p1 : Pt,
  p2 : Pt,
  tol2 : Double,
  depth : Int,
  out : Array[Pt],
) -> Unit {
  let mx = 0.5 * (p0.x + p2.x)
  let my = 0.5 * (p0.y + p2.y)
  let dx = p1.x - mx
  let dy = p1.y - my
  if depth >= 8 || dx * dx + dy * dy <= tol2 {
    out.push(p2)
    return
  }
  let q0 = lerp_pt(p0, p1, 0.5)
  let q1 = lerp_pt(p1, p2, 0.5)
  let r0 = lerp_pt(q0, q1, 0.5)
  flatten_quad_rec(p0, q0, r0, tol2, depth + 1, out)
  flatten_quad_rec(r0, q1, p2, tol2, depth + 1, out)
}

fn flatten_cubic_rec(
  p0 : Pt,
  p1 : Pt,
  p2 : Pt,
  p3 : Pt,
  tol2 : Double,
  depth : Int,
  out : Array[Pt],
) -> Unit {
  let dx = p3.x - p0.x
  let dy = p3.y - p0.y
  let d1 = ((p1.x - p3.x) * dy - (p1.y - p3.y) * dx).abs()
  let d2 = ((p2.x - p3.x) * dy - (p2.y - p3.y) * dx).abs()
  let len2 = dx * dx + dy * dy
  let err2 = (d1 + d2) * (d1 + d2)
  if depth >= 8 || (len2 > 1.0e-12 && err2 <= tol2 * len2 * 16.0) || (len2 <= 1.0e-12 && d1 + d2 <= 1.0e-6) {
    out.push(p3)
    return
  }
  let q0 = lerp_pt(p0, p1, 0.5)
  let q1 = lerp_pt(p1, p2, 0.5)
  let q2 = lerp_pt(p2, p3, 0.5)
  let r0 = lerp_pt(q0, q1, 0.5)
  let r1 = lerp_pt(q1, q2, 0.5)
  let s0 = lerp_pt(r0, r1, 0.5)
  flatten_cubic_rec(p0, q0, r0, s0, tol2, depth + 1, out)
  flatten_cubic_rec(s0, r1, q2, p3, tol2, depth + 1, out)
}

pub fn flatten_path(cmds : Array[PathCmd], tol : Double) -> Array[Subpath] {
  let subs : Array[Subpath] = []
  let mut pts : Array[Pt] = []
  let mut cur : Pt = { x: 0.0, y: 0.0 }
  let mut start : Pt = { x: 0.0, y: 0.0 }
  let tol2 = tol * tol

  for i = 0; i < cmds.length(); i = i + 1 {
    match cmds[i] {
      MoveTo(p) => {
        if pts.length() >= 2 {
          subs.push({ pts, closed: false })
        }
        pts = [p]
        cur = p
        start = p
      }
      LineTo(p) => {
        if dist(cur, p) > 1.0e-7 {
          pts.push(p)
          cur = p
        }
      }
      QuadTo(c, p) => {
        flatten_quad_rec(cur, c, p, tol2, 0, pts)
        cur = p
      }
      CubicTo(c1, c2, p) => {
        flatten_cubic_rec(cur, c1, c2, p, tol2, 0, pts)
        cur = p
      }
      Close => {
        if pts.length() >= 2 {
          // Avoid duplicate closing point if already at start
          if dist(cur, start) <= 1.0e-6 && pts.length() > 2 {
            ignore(pts.pop())
          }
          subs.push({ pts, closed: true })
        }
        pts = [start]
        cur = start
      }
    }
  }
  if pts.length() >= 2 {
    subs.push({ pts, closed: false })
  }
  subs
}
