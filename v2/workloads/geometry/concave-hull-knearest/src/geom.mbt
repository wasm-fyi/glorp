pub struct Point {
  x : Double
  y : Double
}

pub fn pt(x : Double, y : Double) -> Point {
  { x, y }
}

pub fn dist2(a : Point, b : Point) -> Double {
  let dx = b.x - a.x
  let dy = b.y - a.y
  dx * dx + dy * dy
}

pub fn orient(a : Point, b : Point, c : Point) -> Double {
  (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
}

fn on_segment(p : Point, a : Point, b : Point) -> Bool {
  let min_x = if a.x < b.x { a.x } else { b.x }
  let max_x = if a.x > b.x { a.x } else { b.x }
  let min_y = if a.y < b.y { a.y } else { b.y }
  let max_y = if a.y > b.y { a.y } else { b.y }
  p.x >= min_x - 1.0e-12 &&
  p.x <= max_x + 1.0e-12 &&
  p.y >= min_y - 1.0e-12 &&
  p.y <= max_y + 1.0e-12
}

pub fn segments_intersect(a : Point, b : Point, c : Point, d : Point) -> Bool {
  let o1 = orient(a, b, c)
  let o2 = orient(a, b, d)
  let o3 = orient(c, d, a)
  let o4 = orient(c, d, b)
  let eps = 1.0e-11
  if ((o1 > eps && o2 < -eps) || (o1 < -eps && o2 > eps)) &&
     ((o3 > eps && o4 < -eps) || (o3 < -eps && o4 > eps)) {
    return true
  }
  if o1.abs() <= eps && on_segment(c, a, b) {
    return true
  }
  if o2.abs() <= eps && on_segment(d, a, b) {
    return true
  }
  if o3.abs() <= eps && on_segment(a, c, d) {
    return true
  }
  if o4.abs() <= eps && on_segment(b, c, d) {
    return true
  }
  false
}

pub fn point_in_or_on_polygon(p : Point, poly : Array[Point]) -> Bool {
  let n = poly.length()
  let mut inside = false
  for i = 0; i < n; i = i + 1 {
    let a = poly[i]
    let b = poly[(i + 1) % n]
    if orient(a, b, p).abs() <= 1.0e-9 && on_segment(p, a, b) {
      return true
    }
    let cond_y = (a.y > p.y) != (b.y > p.y)
    if cond_y {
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

fn rand_unit(rng : Ref[UInt64]) -> Double {
  rng.val = xorshift64(rng.val)
  let bits = (rng.val >> 11) & 0x1FFFFFFFFFFFFFUL
  bits.to_double() / 9007199254740992.0
}

// Generate non-convex point clouds (C-crescent, L-bracket, star, twin-lobe)
pub fn generate_concave_cloud(kind : Int, n : Int, seed : UInt64) -> Array[Point] {
  let rng = Ref(seed ^ 0x9E3779B97F4A7C15UL)
  let pts : Array[Point] = Array(capacity=n)
  if kind == 0 {
    // L-shaped bracket
    for i = 0; i < n; i = i + 1 {
      let u = rand_unit(rng)
      let v = rand_unit(rng)
      if i % 2 == 0 {
        pts.push(pt(u * 100.0, v * 28.0))
      } else {
        pts.push(pt(u * 28.0, 28.0 + v * 72.0))
      }
    }
  } else if kind == 1 {
    // U-shaped channel
    for i = 0; i < n; i = i + 1 {
      let u = rand_unit(rng)
      let v = rand_unit(rng)
      let part = i % 3
      if part == 0 {
        pts.push(pt(u * 24.0, v * 90.0))
      } else if part == 1 {
        pts.push(pt(76.0 + u * 24.0, v * 90.0))
      } else {
        pts.push(pt(24.0 + u * 52.0, v * 24.0))
      }
    }
  } else if kind == 2 {
    // C-shaped crescent using rejection sampling in an annulus sector
    let mut count = 0
    while count < n {
      let x = (rand_unit(rng) * 2.0 - 1.0) * 80.0
      let y = (rand_unit(rng) * 2.0 - 1.0) * 80.0
      let r2 = x * x + y * y
      if r2 >= 1225.0 && r2 <= 6400.0 && !(x > 25.0 && y.abs() < 28.0) {
        pts.push(pt(x, y))
        count = count + 1
      }
    }
  } else {
    // Cross / plus shape
    for i = 0; i < n; i = i + 1 {
      let u = rand_unit(rng)
      let v = rand_unit(rng)
      if i % 2 == 0 {
        pts.push(pt((u - 0.5) * 120.0, (v - 0.5) * 30.0))
      } else {
        pts.push(pt((u - 0.5) * 30.0, (v - 0.5) * 120.0))
      }
    }
  }
  pts
}

pub fn deduplicate_points(pts : Array[Point]) -> Array[Point] {
  let sorted = pts.copy()
  sorted.sort_by(fn(a, b) {
    if a.x < b.x {
      -1
    } else if a.x > b.x {
      1
    } else if a.y < b.y {
      -1
    } else if a.y > b.y {
      1
    } else {
      0
    }
  })
  let out : Array[Point] = Array(capacity=sorted.length())
  for i = 0; i < sorted.length(); i = i + 1 {
    if out.length() == 0 || dist2(out[out.length() - 1], sorted[i]) > 1.0e-12 {
      out.push(sorted[i])
    }
  }
  out
}

pub fn polygon_area_and_perim(poly : Array[Point]) -> (Double, Double) {
  let k = poly.length()
  if k < 3 {
    return (0.0, 0.0)
  }
  let mut area2 = 0.0
  let mut perim = 0.0
  for i = 0; i < k; i = i + 1 {
    let a = poly[i]
    let b = poly[(i + 1) % k]
    area2 = area2 + (a.x * b.y - b.x * a.y)
    perim = perim + dist2(a, b).sqrt()
  }
  (area2.abs() * 0.5, perim)
}
