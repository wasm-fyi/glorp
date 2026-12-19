pub struct Pt2 {
  x : Double
  y : Double
}

pub fn pt2(x : Double, y : Double) -> Pt2 {
  { x, y }
}

pub fn signed_area(ring : Array[Pt2]) -> Double {
  let n = ring.length()
  if n < 3 {
    return 0.0
  }
  let mut s = 0.0
  for i = 0; i < n; i = i + 1 {
    let a = ring[i]
    let b = ring[(i + 1) % n]
    s += a.x * b.y - b.x * a.y
  }
  0.5 * s
}

pub fn ensure_orientation(ring : Array[Pt2], want_ccw : Bool) -> Array[Pt2] {
  let a = signed_area(ring)
  let out = ring.copy()
  if (want_ccw && a < 0.0) || (!want_ccw && a > 0.0) {
    out.rev_in_place()
  }
  out
}

pub fn point_in_ring(p : Pt2, ring : Array[Pt2]) -> Bool {
  let n = ring.length()
  let mut inside = false
  let mut j = n - 1
  for i = 0; i < n; i = i + 1 {
    let a = ring[i]
    let b = ring[j]
    if (a.y > p.y) != (b.y > p.y) {
      let x_int = a.x + (p.y - a.y) * (b.x - a.x) / (b.y - a.y)
      if p.x < x_int {
        inside = !inside
      }
    }
    j = i
  }
  inside
}

pub fn point_in_poly_with_holes(
  p : Pt2,
  rings : Array[Array[Pt2]],
) -> Bool {
  let mut parity = false
  for i = 0; i < rings.length(); i = i + 1 {
    if point_in_ring(p, rings[i]) {
      parity = !parity
    }
  }
  parity
}

/// Proper segment intersection returning (pt, ts, tc, entering_subject_to_clipper).
pub fn segment_intersect(
  sa : Pt2,
  sb : Pt2,
  ca : Pt2,
  cb : Pt2,
) -> (Pt2, Double, Double, Bool)? {
  let sx = sb.x - sa.x
  let sy = sb.y - sa.y
  let cx = cb.x - ca.x
  let cy = cb.y - ca.y
  let denom = sx * cy - sy * cx
  if denom.abs() < 1.0e-12 {
    return None
  }
  let dx = ca.x - sa.x
  let dy = ca.y - sa.y
  let ts = (dx * cy - dy * cx) / denom
  let tc = (dx * sy - dy * sx) / denom
  let eps = 1.0e-8
  if ts > eps && ts < 1.0 - eps && tc > eps && tc < 1.0 - eps {
    let px = sa.x + ts * sx
    let py = sa.y + ts * sy
    // cross(c_dir, s_dir) = cx * sy - cy * sx = -denom
    let entering = -denom > 0.0
    Some((pt2(px, py), ts, tc, entering))
  } else {
    None
  }
}
