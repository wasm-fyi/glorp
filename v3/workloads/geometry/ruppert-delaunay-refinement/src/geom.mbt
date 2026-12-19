pub fn orient2d(
  ax : Double,
  ay : Double,
  bx : Double,
  by : Double,
  cx : Double,
  cy : Double,
) -> Double {
  (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
}

pub fn dist2(ax : Double, ay : Double, bx : Double, by : Double) -> Double {
  let dx = bx - ax
  let dy = by - ay
  dx * dx + dy * dy
}

/// Returns > 0 if d lies strictly inside the circumcircle of CCW triangle (a, b, c).
pub fn incircle(
  ax : Double,
  ay : Double,
  bx : Double,
  by : Double,
  cx : Double,
  cy : Double,
  dx : Double,
  dy : Double,
) -> Double {
  let adx = ax - dx
  let ady = ay - dy
  let bdx = bx - dx
  let bdy = by - dy
  let cdx = cx - dx
  let cdy = cy - dy
  let alift = adx * adx + ady * ady
  let blift = bdx * bdx + bdy * bdy
  let clift = cdx * cdx + cdy * cdy
  let ab = adx * bdy - bdx * ady
  let bc = bdx * cdy - cdx * bdy
  let ca = cdx * ady - adx * cdy
  alift * bc + blift * ca + clift * ab
}

pub fn circumcircle(
  ax : Double,
  ay : Double,
  bx : Double,
  by : Double,
  cx : Double,
  cy : Double,
) -> (Double, Double, Double) {
  let bx1 = bx - ax
  let by1 = by - ay
  let cx1 = cx - ax
  let cy1 = cy - ay
  let d = 2.0 * (bx1 * cy1 - by1 * cx1)
  if d.abs() < 1.0e-18 {
    return (
      (ax + bx + cx) / 3.0,
      (ay + by + cy) / 3.0,
      1.0e30,
    )
  }
  let b2 = bx1 * bx1 + by1 * by1
  let c2 = cx1 * cx1 + cy1 * cy1
  let ux = (cy1 * b2 - by1 * c2) / d
  let uy = (bx1 * c2 - cx1 * b2) / d
  (ax + ux, ay + uy, ux * ux + uy * uy)
}

pub fn tri_b_ratio2(
  ax : Double,
  ay : Double,
  bx : Double,
  by : Double,
  cx : Double,
  cy : Double,
  r2 : Double,
) -> Double {
  let l0 = dist2(ax, ay, bx, by)
  let l1 = dist2(bx, by, cx, cy)
  let l2 = dist2(cx, cy, ax, ay)
  let mut min_l = l0
  if l1 < min_l {
    min_l = l1
  }
  if l2 < min_l {
    min_l = l2
  }
  if min_l < 1.0e-20 {
    1.0e30
  } else {
    r2 / min_l
  }
}

pub fn encroaches_diametral(
  ax : Double,
  ay : Double,
  bx : Double,
  by : Double,
  px : Double,
  py : Double,
) -> Bool {
  let l2 = dist2(ax, ay, bx, by)
  if l2 < 1.0e-22 {
    return false
  }
  let dot = (ax - px) * (bx - px) + (ay - py) * (by - py)
  dot < -1.0e-9 * l2
}

pub fn seg_properly_crosses(
  ax : Double,
  ay : Double,
  bx : Double,
  by : Double,
  cx : Double,
  cy : Double,
  dx : Double,
  dy : Double,
) -> Bool {
  let o1 = orient2d(ax, ay, bx, by, cx, cy)
  let o2 = orient2d(ax, ay, bx, by, dx, dy)
  let o3 = orient2d(cx, cy, dx, dy, ax, ay)
  let o4 = orient2d(cx, cy, dx, dy, bx, by)
  let eps = 1.0e-11
  ((o1 > eps && o2 < -eps) || (o1 < -eps && o2 > eps)) &&
  ((o3 > eps && o4 < -eps) || (o3 < -eps && o4 > eps))
}

pub fn point_on_segment(
  ax : Double,
  ay : Double,
  bx : Double,
  by : Double,
  px : Double,
  py : Double,
) -> Bool {
  let l2 = dist2(ax, ay, bx, by)
  if l2 < 1.0e-20 {
    return false
  }
  let area = orient2d(ax, ay, bx, by, px, py).abs()
  if area * area > 1.0e-14 * l2 {
    return false
  }
  let dot = (px - ax) * (bx - ax) + (py - ay) * (by - ay)
  dot > 1.0e-9 * l2 && dot < (1.0 - 1.0e-9) * l2
}

pub fn min_angle_sin2(
  ax : Double,
  ay : Double,
  bx : Double,
  by : Double,
  cx : Double,
  cy : Double,
) -> Double {
  let ab2 = dist2(ax, ay, bx, by)
  let bc2 = dist2(bx, by, cx, cy)
  let ca2 = dist2(cx, cy, ax, ay)
  let area2 = orient2d(ax, ay, bx, by, cx, cy)
  let a2 = area2 * area2
  if ab2 * bc2 * ca2 < 1.0e-24 {
    return 0.0
  }
  let s_a = a2 / (ab2 * ca2)
  let s_b = a2 / (ab2 * bc2)
  let s_c = a2 / (bc2 * ca2)
  let mut m = s_a
  if s_b < m {
    m = s_b
  }
  if s_c < m {
    m = s_c
  }
  m
}
