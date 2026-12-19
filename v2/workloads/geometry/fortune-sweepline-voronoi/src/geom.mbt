// 2D geometry primitives: parabolic breakpoint solver, circumcircle detector,
// and Liang-Barsky bounding-box edge clipper.

pub struct Site {
  x : Double
  y : Double
}

pub struct VEdge {
  start_x : Double
  start_y : Double
  mut end_x : Double
  mut end_y : Double
  has_start : Bool
  mut has_end : Bool
  left_site : Int
  right_site : Int
  dir_x : Double
  dir_y : Double
}

pub fn ccw(a : Site, b : Site, c : Site) -> Double {
  (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
}

// Compute circumcircle of (a, b, c). Returns (valid, cx, cy, bottom_y)
// where breakpoints (a, b) and (b, c) converge in top-to-bottom sweep iff ccw(a, b, c) < 0.
pub fn circle_event_circle(
  a : Site,
  b : Site,
  c : Site,
) -> (Bool, Double, Double, Double) {
  // Converges in top-to-bottom (y-down sweep) iff ccw(a, b, c) < 0
  let cross = ccw(a, b, c)
  if cross >= -1.0e-12 {
    return (false, 0.0, 0.0, 0.0)
  }
  let ax = a.x
  let ay = a.y
  let bx = b.x - ax
  let by = b.y - ay
  let cx = c.x - ax
  let cy = c.y - ay
  let d = 2.0 * (bx * cy - by * cx)
  if d.abs() <= 1.0e-14 {
    return (false, 0.0, 0.0, 0.0)
  }
  let b2 = bx * bx + by * by
  let c2 = cx * cx + cy * cy
  let ux = (cy * b2 - by * c2) / d
  let uy = (bx * c2 - cx * b2) / d
  let center_x = ax + ux
  let center_y = ay + uy
  let radius = (ux * ux + uy * uy).sqrt()
  (true, center_x, center_y, center_y - radius)
}

// Compute x-coordinate of the breakpoint between left focus p1 and right focus p2
// for sweep line at y = ly (top-to-bottom sweep, p1.y >= ly, p2.y >= ly).
pub fn breakpoint_x(p1 : Site, p2 : Site, ly : Double) -> Double {
  let dy1 = p1.y - ly
  let dy2 = p2.y - ly
  if dy1 <= 1.0e-12 && dy2 <= 1.0e-12 {
    return 0.5 * (p1.x + p2.x)
  }
  if dy1 <= 1.0e-12 {
    return p1.x
  }
  if dy2 <= 1.0e-12 {
    return p2.x
  }
  if (p1.y - p2.y).abs() <= 1.0e-12 {
    return 0.5 * (p1.x + p2.x)
  }
  let a1 = 0.5 / dy1
  let a2 = 0.5 / dy2
  let a = a1 - a2
  let b = -2.0 * (a1 * p1.x - a2 * p2.x)
  let ly2 = ly * ly
  let c = a1 * (p1.x * p1.x + p1.y * p1.y - ly2) -
    a2 * (p2.x * p2.x + p2.y * p2.y - ly2)
  let mut disc = b * b - 4.0 * a * c
  if disc < 0.0 {
    disc = 0.0
  }
  (-b + disc.sqrt()) / (2.0 * a)
}

// Clip segment (x0, y0) -> (x1, y1) against [xmin, xmax] x [ymin, ymax]
pub fn clip_segment_box(
  x0 : Double,
  y0 : Double,
  x1 : Double,
  y1 : Double,
  xmin : Double,
  ymin : Double,
  xmax : Double,
  ymax : Double,
) -> (Bool, Double, Double, Double, Double) {
  let dx = x1 - x0
  let dy = y1 - y0
  let mut t0 = 0.0
  let mut t1 = 1.0
  let p_arr : FixedArray[Double] = [-dx, dx, -dy, dy]
  let q_arr : FixedArray[Double] = [x0 - xmin, xmax - x0, y0 - ymin, ymax - y0]
  for i = 0; i < 4; i = i + 1 {
    let p = p_arr[i]
    let q = q_arr[i]
    if p.abs() <= 1.0e-15 {
      if q < 0.0 {
        return (false, 0.0, 0.0, 0.0, 0.0)
      }
    } else {
      let r = q / p
      if p < 0.0 {
        if r > t1 {
          return (false, 0.0, 0.0, 0.0, 0.0)
        }
        if r > t0 {
          t0 = r
        }
      } else {
        if r < t0 {
          return (false, 0.0, 0.0, 0.0, 0.0)
        }
        if r < t1 {
          t1 = r
        }
      }
    }
  }
  (true, x0 + t0 * dx, y0 + t0 * dy, x0 + t1 * dx, y0 + t1 * dy)
}
