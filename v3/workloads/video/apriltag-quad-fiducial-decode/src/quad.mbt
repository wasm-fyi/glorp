// Weighted Line-Moment Fitting, Cyclic Corner Segmentation & Quad Extraction

pub struct Pt2d {
  x : Double
  y : Double
}

pub struct Line2d {
  // Normal line equation: nx * x + ny * y + c = 0, with nx^2 + ny^2 = 1
  nx : Double
  ny : Double
  c : Double
  mse : Double
}

pub struct Quad2d {
  corners : Array[Pt2d] // 4 corners in CCW order
  area : Double
  fit_err : Double
}

pub fn fit_line_segment(pts : Array[EdgePt], i0 : Int, i1 : Int) -> Line2d {
  let n = pts.length()
  let count = if i1 >= i0 { i1 - i0 + 1 } else { (n - i0) + i1 + 1 }
  if count < 2 {
    return { nx: 1.0, ny: 0.0, c: 0.0, mse: 1.0e9 }
  }
  let mut mx = 0.0
  let mut my = 0.0
  let mut mw = 0.0
  for step = 0; step < count; step = step + 1 {
    let p = pts[(i0 + step) % n]
    let w = @math.hypot(p.gx, p.gy) + 1.0
    mx = mx + w * p.x
    my = my + w * p.y
    mw = mw + w
  }
  mx = mx / mw
  my = my / mw

  let mut cxx = 0.0
  let mut cxy = 0.0
  let mut cyy = 0.0
  for step = 0; step < count; step = step + 1 {
    let p = pts[(i0 + step) % n]
    let w = @math.hypot(p.gx, p.gy) + 1.0
    let dx = p.x - mx
    let dy = p.y - my
    cxx = cxx + w * dx * dx
    cxy = cxy + w * dx * dy
    cyy = cyy + w * dy * dy
  }
  cxx = cxx / mw
  cxy = cxy / mw
  cyy = cyy / mw

  // Smallest eigenvalue of 2x2 symmetric covariance gives unit normal (nx, ny)
  let tr = cxx + cyy
  let diff = cxx - cyy
  let disc = @math.hypot(diff, 2.0 * cxy)
  let lam_min = 0.5 * (tr - disc)
  let mut nx = 0.0
  let mut ny = 1.0
  if cxy.abs() > 1.0e-12 || (cxx - lam_min).abs() > 1.0e-12 {
    let vx = lam_min - cyy
    let vy = cxy
    let len = @math.hypot(vx, vy)
    if len > 1.0e-12 {
      nx = vx / len
      ny = vy / len
    } else {
      nx = if cxx < cyy { 1.0 } else { 0.0 }
      ny = if cxx < cyy { 0.0 } else { 1.0 }
    }
  }
  let c = -(nx * mx + ny * my)

  let mut err_sum = 0.0
  for step = 0; step < count; step = step + 1 {
    let p = pts[(i0 + step) % n]
    let d = nx * p.x + ny * p.y + c
    err_sum = err_sum + d * d
  }
  { nx, ny, c, mse: err_sum / count.to_double() }
}

fn intersect_lines(l1 : Line2d, l2 : Line2d) -> (Bool, Pt2d) {
  let det = l1.nx * l2.ny - l2.nx * l1.ny
  if det.abs() < 1.0e-7 {
    return (false, { x: 0.0, y: 0.0 })
  }
  let x = (l1.ny * l2.c - l2.ny * l1.c) / det
  let y = (l2.nx * l1.c - l1.nx * l2.c) / det
  (true, { x, y })
}

fn sort_cluster_by_angle(pts : Array[EdgePt]) -> Unit {
  let n = pts.length()
  let mut cx = 0.0
  let mut cy = 0.0
  for i = 0; i < n; i = i + 1 {
    cx = cx + pts[i].x
    cy = cy + pts[i].y
  }
  cx = cx / n.to_double()
  cy = cy / n.to_double()
  for i = 0; i < n; i = i + 1 {
    pts[i].theta = @math.atan2(pts[i].y - cy, pts[i].x - cx)
  }
  // Insertion sort (clusters are typically 30..300 points)
  for i = 1; i < n; i = i + 1 {
    let key = pts[i]
    let mut j = i - 1
    while j >= 0 && pts[j].theta > key.theta {
      pts[j + 1] = pts[j]
      j = j - 1
    }
    pts[j + 1] = key
  }
}

pub fn fit_quad_to_cluster(cluster : EdgeCluster, w : Int, h : Int) -> (Bool, Quad2d) {
  let pts = cluster.pts
  let n = pts.length()
  let empty_quad : Quad2d = { corners: [], area: 0.0, fit_err: 1.0e9 }
  if n < 24 {
    return (false, empty_quad)
  }
  sort_cluster_by_angle(pts)

  let mut cx = 0.0
  let mut cy = 0.0
  for i = 0; i < n; i = i + 1 {
    cx = cx + pts[i].x
    cy = cy + pts[i].y
  }
  cx = cx / n.to_double()
  cy = cy / n.to_double()

  // Corner 0: point furthest from centroid
  let mut c0 = 0
  let mut max_d2 = -1.0
  for i = 0; i < n; i = i + 1 {
    let dx = pts[i].x - cx
    let dy = pts[i].y - cy
    let d2 = dx * dx + dy * dy
    if d2 > max_d2 {
      max_d2 = d2
      c0 = i
    }
  }

  // Corner 2: point furthest from corner 0
  let mut c2 = (c0 + n / 2) % n
  let mut max_opp = -1.0
  for i = 0; i < n; i = i + 1 {
    let dx = pts[i].x - pts[c0].x
    let dy = pts[i].y - pts[c0].y
    let d2 = dx * dx + dy * dy
    if d2 > max_opp {
      max_opp = d2
      c2 = i
    }
  }

  // Corner 1: max distance from chord c0->c2 on arc (c0..c2)
  // Corner 3: max distance from chord c2->c0 on arc (c2..c0)
  let dx02 = pts[c2].x - pts[c0].x
  let dy02 = pts[c2].y - pts[c0].y
  let len02 = @math.hypot(dx02, dy02)
  if len02 < 8.0 {
    return (false, empty_quad)
  }

  let mut c1 = (c0 + 1) % n
  let mut best1 = -1.0
  let mut idx = (c0 + 1) % n
  while idx != c2 {
    let area = ((pts[idx].x - pts[c0].x) * dy02 - (pts[idx].y - pts[c0].y) * dx02).abs()
    if area > best1 {
      best1 = area
      c1 = idx
    }
    idx = (idx + 1) % n
  }

  let mut c3 = (c2 + 1) % n
  let mut best3 = -1.0
  idx = (c2 + 1) % n
  while idx != c0 {
    let area = ((pts[idx].x - pts[c0].x) * dy02 - (pts[idx].y - pts[c0].y) * dx02).abs()
    if area > best3 {
      best3 = area
      c3 = idx
    }
    idx = (idx + 1) % n
  }

  let peaks : Array[Int] = [c0, c1, c2, c3]
  for i = 1; i < 4; i = i + 1 {
    let v = peaks[i]
    let mut j = i - 1
    while j >= 0 && peaks[j] > v {
      peaks[j + 1] = peaks[j]
      j = j - 1
    }
    peaks[j + 1] = v
  }

  // Fit 4 edge lines between consecutive corners (shrunk by 2 pts to avoid corner rounding)
  let lines : Array[Line2d] = []
  let mut total_mse = 0.0
  for s = 0; s < 4; s = s + 1 {
    let a = peaks[s]
    let b = peaks[(s + 1) % 4]
    let seg_len = if b >= a { b - a } else { (n - a) + b }
    if seg_len < 5 {
      return (false, empty_quad)
    }
    let trim = if seg_len >= 10 { 2 } else { 1 }
    let s0 = (a + trim) % n
    let s1 = (b - trim + n) % n
    let lf = fit_line_segment(pts, s0, s1)
    if lf.mse > 3.5 {
      return (false, empty_quad)
    }
    total_mse = total_mse + lf.mse
    lines.push(lf)
  }

  // Intersect adjacent lines to recover sub-pixel quad corners
  let corners : Array[Pt2d] = []
  for s = 0; s < 4; s = s + 1 {
    let l1 = lines[s]
    let l2 = lines[(s + 1) % 4]
    let (ok, pt) = intersect_lines(l1, l2)
    if !ok || pt.x < 1.0 || pt.x >= (w - 1).to_double() || pt.y < 1.0 || pt.y >= (h - 1).to_double() {
      return (false, empty_quad)
    }
    corners.push(pt)
  }

  // Compute signed area via shoelace formula and ensure CCW orientation
  let mut area2 = 0.0
  for s = 0; s < 4; s = s + 1 {
    let p0 = corners[s]
    let p1 = corners[(s + 1) % 4]
    area2 = area2 + (p0.x * p1.y - p1.x * p0.y)
  }
  if area2 < 0.0 {
    let tmp = corners[1]
    corners[1] = corners[3]
    corners[3] = tmp
    area2 = -area2
  }
  let area = 0.5 * area2
  if area < 120.0 {
    return (false, empty_quad)
  }

  // Verify convexity (all 4 cross products positive)
  for s = 0; s < 4; s = s + 1 {
    let p0 = corners[s]
    let p1 = corners[(s + 1) % 4]
    let p2 = corners[(s + 2) % 4]
    let cross = (p1.x - p0.x) * (p2.y - p1.y) - (p1.y - p0.y) * (p2.x - p1.x)
    if cross <= 0.0 {
      return (false, empty_quad)
    }
  }

  (true, { corners, area, fit_err: total_mse * 0.25 })
}
