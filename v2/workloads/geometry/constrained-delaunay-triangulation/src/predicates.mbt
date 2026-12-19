pub struct Point {
  x : Double
  y : Double
}

pub fn pt(x : Double, y : Double) -> Point {
  { x, y }
}

pub fn orient(a : Point, b : Point, c : Point) -> Double {
  (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
}

pub fn dist2(a : Point, b : Point) -> Double {
  let dx = b.x - a.x
  let dy = b.y - a.y
  dx * dx + dy * dy
}

// Positive iff d lies strictly inside the circumcircle of CCW triangle (a, b, c)
pub fn incircle(a : Point, b : Point, c : Point, d : Point) -> Double {
  let ax = a.x - d.x
  let ay = a.y - d.y
  let bx = b.x - d.x
  let by = b.y - d.y
  let cx = c.x - d.x
  let cy = c.y - d.y
  let a2 = ax * ax + ay * ay
  let b2 = bx * bx + by * by
  let c2 = cx * cx + cy * cy
  a2 * (bx * cy - cx * by) -
  b2 * (ax * cy - cx * ay) +
  c2 * (ax * by - bx * ay)
}

// True iff open segment (a, b) properly intersects open segment (c, d)
pub fn segments_properly_cross(
  a : Point,
  b : Point,
  c : Point,
  d : Point
) -> Bool {
  let o1 = orient(a, b, c)
  let o2 = orient(a, b, d)
  let o3 = orient(c, d, a)
  let o4 = orient(c, d, b)
  let eps = 1.0e-10
  ((o1 > eps && o2 < -eps) || (o1 < -eps && o2 > eps)) &&
  ((o3 > eps && o4 < -eps) || (o3 < -eps && o4 > eps))
}

pub fn poly_signed_area(pts : Array[Point], loop_idx : Array[Int]) -> Double {
  let k = loop_idx.length()
  let mut area2 = 0.0
  for i = 0; i < k; i = i + 1 {
    let a = pts[loop_idx[i]]
    let b = pts[loop_idx[(i + 1) % k]]
    area2 = area2 + (a.x * b.y - b.x * a.y)
  }
  area2 * 0.5
}

pub fn point_in_poly(p : Point, pts : Array[Point], loop_idx : Array[Int]) -> Bool {
  let k = loop_idx.length()
  let mut inside = false
  for i = 0; i < k; i = i + 1 {
    let a = pts[loop_idx[i]]
    let b = pts[loop_idx[(i + 1) % k]]
    if (a.y > p.y) != (b.y > p.y) {
      let x_int = a.x + (p.y - a.y) * (b.x - a.x) / (b.y - a.y)
      if p.x < x_int {
        inside = !inside
      }
    }
  }
  inside
}

pub fn xorshift64(s : UInt64) -> UInt64 {
  let mut x = s
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  x
}

pub fn rand_unit(rng : Ref[UInt64]) -> Double {
  rng.val = xorshift64(rng.val)
  let bits = (rng.val >> 11) & 0x1FFFFFFFFFFFFFUL
  bits.to_double() / 9007199254740992.0
}

// Deterministic Chebyshev / rational-free cos/sin approximation on [0, 2pi] not needed:
// use exact polygon templates + jittered Steiner points inside domain!
pub struct DomainSpec {
  pts : Array[Point]
  outer : Array[Int]
  holes : Array[Array[Int]]
  constraints : Array[(Int, Int)]
  expected_area : Double
}

pub fn build_domain(kind : Int, steiner_target : Int, seed : UInt64) -> DomainSpec {
  let pts : Array[Point] = []
  let outer : Array[Int] = []
  let holes : Array[Array[Int]] = []
  let constraints : Array[(Int, Int)] = []

  if kind == 0 {
    // Concave U-channel outer boundary with a tilted diamond hole
    let ox = [0.0, 120.0, 120.0, 86.0, 86.0, 34.0, 34.0, 0.0]
    let oy = [0.0, 0.0, 100.0, 100.0, 34.0, 34.0, 100.0, 100.0]
    for i = 0; i < ox.length(); i = i + 1 {
      outer.push(pts.length())
      pts.push(pt(ox[i], oy[i]))
    }
    // Hole (CW winding or stored as loop; area taken via abs)
    let hx = [60.0, 74.0, 60.0, 46.0]
    let hy = [8.0, 18.0, 28.0, 18.0]
    let h0 : Array[Int] = []
    for i = 0; i < hx.length(); i = i + 1 {
      h0.push(pts.length())
      pts.push(pt(hx[i], hy[i]))
    }
    holes.push(h0)
  } else if kind == 1 {
    // Non-convex star-like 12-gon with 2 rectangular holes
    let ox = [
      50.0, 72.0, 100.0, 82.0, 105.0, 70.0, 50.0, 30.0, -5.0, 18.0, 0.0, 28.0,
    ]
    let oy = [
      0.0, 22.0, 15.0, 48.0, 80.0, 75.0, 105.0, 75.0, 80.0, 48.0, 15.0, 22.0,
    ]
    for i = 0; i < ox.length(); i = i + 1 {
      outer.push(pts.length())
      pts.push(pt(ox[i], oy[i]))
    }
    let h1 : Array[Int] = []
    let h1x = [34.0, 46.0, 46.0, 34.0]
    let h1y = [36.0, 36.0, 58.0, 58.0]
    for i = 0; i < 4; i = i + 1 {
      h1.push(pts.length())
      pts.push(pt(h1x[i], h1y[i]))
    }
    holes.push(h1)

    let h2 : Array[Int] = []
    let h2x = [56.0, 68.0, 68.0, 56.0]
    let h2y = [38.0, 38.0, 60.0, 60.0]
    for i = 0; i < 4; i = i + 1 {
      h2.push(pts.length())
      pts.push(pt(h2x[i], h2y[i]))
    }
    holes.push(h2)
  } else {
    // Stepped bracket polygon with hexagonal hole
    let ox = [
      0.0, 110.0, 110.0, 80.0, 80.0, 55.0, 55.0, 25.0, 25.0, 0.0,
    ]
    let oy = [
      0.0, 0.0, 60.0, 60.0, 95.0, 95.0, 65.0, 65.0, 95.0, 95.0,
    ]
    for i = 0; i < ox.length(); i = i + 1 {
      outer.push(pts.length())
      pts.push(pt(ox[i], oy[i]))
    }
    let h0 : Array[Int] = []
    let hx = [48.0, 66.0, 74.0, 66.0, 48.0, 40.0]
    let hy = [14.0, 14.0, 28.0, 42.0, 42.0, 28.0]
    for i = 0; i < 6; i = i + 1 {
      h0.push(pts.length())
      pts.push(pt(hx[i], hy[i]))
    }
    holes.push(h0)
  }

  for i = 0; i < outer.length(); i = i + 1 {
    constraints.push((outer[i], outer[(i + 1) % outer.length()]))
  }
  for hi = 0; hi < holes.length(); hi = hi + 1 {
    let h = holes[hi]
    for i = 0; i < h.length(); i = i + 1 {
      constraints.push((h[i], h[(i + 1) % h.length()]))
    }
  }

  let mut exp_area = poly_signed_area(pts, outer).abs()
  for hi = 0; hi < holes.length(); hi = hi + 1 {
    exp_area = exp_area - poly_signed_area(pts, holes[hi]).abs()
  }

  // Add interior Steiner points well separated from boundary/hole segments
  let rng = Ref(seed ^ 0xD1B54A32D192ED03UL)
  let mut added = 0
  let mut attempts = 0
  while added < steiner_target && attempts < steiner_target * 20 {
    attempts = attempts + 1
    let x = -2.0 + rand_unit(rng) * 124.0
    let y = 2.0 + rand_unit(rng) * 102.0
    let p = pt(x, y)
    if !point_in_poly(p, pts, outer) {
      continue
    }
    let mut in_hole = false
    for hi = 0; hi < holes.length(); hi = hi + 1 {
      if point_in_poly(p, pts, holes[hi]) {
        in_hole = true
        break
      }
    }
    if in_hole {
      continue
    }
    // Keep minimum distance from existing points and constraint edges
    let mut too_close = false
    for i = 0; i < pts.length(); i = i + 1 {
      if dist2(p, pts[i]) < 6.0 {
        too_close = true
        break
      }
    }
    if too_close {
      continue
    }
    for ci = 0; ci < constraints.length(); ci = ci + 1 {
      let (ua, ub) = constraints[ci]
      let a = pts[ua]
      let b = pts[ub]
      let abx = b.x - a.x
      let aby = b.y - a.y
      let len2 = abx * abx + aby * aby
      let mut t = ((p.x - a.x) * abx + (p.y - a.y) * aby) / len2
      if t < 0.0 {
        t = 0.0
      } else if t > 1.0 {
        t = 1.0
      }
      let px = a.x + t * abx
      let py = a.y + t * aby
      if (p.x - px) * (p.x - px) + (p.y - py) * (p.y - py) < 2.25 {
        too_close = true
        break
      }
    }
    if !too_close {
      pts.push(p)
      added = added + 1
    }
  }

  { pts, outer, holes, constraints, expected_area: exp_area }
}
