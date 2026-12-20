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

pub fn pt_eq(a : Point, b : Point) -> Bool {
  a.x == b.x && a.y == b.y
}

pub fn pt_less(a : Point, b : Point) -> Bool {
  if a.x != b.x {
    a.x < b.x
  } else {
    a.y < b.y
  }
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

pub fn generate_cloud(kind : Int, n : Int, seed : UInt64) -> Array[Point] {
  let rng = Ref::new(seed ^ 0x9E3779B97F4A7C15UL)
  let pts : Array[Point] = Array::new(capacity=n)
  if kind == 0 {
    // Low-hull-size cloud inside a regular polygon / diamond + interior noise
    for i = 0; i < n; i = i + 1 {
      let u = rand_unit(rng) * 2.0 - 1.0
      let v = rand_unit(rng) * 2.0 - 1.0
      let s = 0.45 + 0.5 * rand_unit(rng)
      let x = u * s * 100.0
      let y = v * s * 100.0
      pts.push(pt(x, y))
    }
  } else if kind == 1 {
    // Clustered pseudo-Gaussian blobs (3 clusters)
    let cx = [-60.0, 75.0, -10.0]
    let cy = [-40.0, -25.0, 80.0]
    for i = 0; i < n; i = i + 1 {
      let c = i % 3
      let mut sx = 0.0
      let mut sy = 0.0
      for _k = 0; _k < 4; _k = _k + 1 {
        sx = sx + rand_unit(rng) - 0.5
        sy = sy + rand_unit(rng) - 0.5
      }
      pts.push(pt(cx[c] + sx * 42.0, cy[c] + sy * 42.0))
    }
  } else if kind == 2 {
    // High-output-fraction parabolic + concentric ring points
    for i = 0; i < n; i = i + 1 {
      if i % 3 == 0 {
        let t = (i.to_double() / n.to_double()) * 2.0 - 1.0
        pts.push(pt(t * 120.0, t * t * 120.0 - 60.0))
      } else {
        let x = (rand_unit(rng) - 0.5) * 180.0
        let y = (rand_unit(rng) - 0.5) * 90.0
        pts.push(pt(x, y))
      }
    }
  } else {
    // Integer lattice with collinear edges and duplicates
    for i = 0; i < n; i = i + 1 {
      rng.val = xorshift64(rng.val)
      let gx = ((rng.val & 31UL).to_int() - 16).to_double() * 5.0
      let gy = (((rng.val >> 5) & 31UL).to_int() - 16).to_double() * 5.0
      pts.push(pt(gx, gy))
    }
  }
  pts
}

pub fn sort_points_unique(pts : Array[Point]) -> Array[Point] {
  let arr = pts.copy()
  arr.sort_by(fn(a, b) {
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
  let out : Array[Point] = Array::new(capacity=arr.length())
  for i = 0; i < arr.length(); i = i + 1 {
    if out.length() == 0 || !pt_eq(out[out.length() - 1], arr[i]) {
      out.push(arr[i])
    }
  }
  out
}

pub fn hull_perimeter_and_area(hull : Array[Point]) -> (Double, Double) {
  let k = hull.length()
  if k < 2 {
    return (0.0, 0.0)
  }
  let mut perim = 0.0
  let mut area2 = 0.0
  for i = 0; i < k; i = i + 1 {
    let a = hull[i]
    let b = hull[(i + 1) % k]
    perim = perim + dist2(a, b).sqrt()
    area2 = area2 + (a.x * b.y - b.x * a.y)
  }
  (perim, area2 * 0.5)
}
