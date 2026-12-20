fn fnv1a64_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn cos_sin(a_in : Double) -> (Double, Double) {
  let pi = 3.141592653589793
  let two_pi = 6.283185307179586
  let half_pi = 1.5707963267948966
  let k = (a_in / two_pi).floor()
  let mut x = a_in - k * two_pi
  if x > pi {
    x = x - two_pi
  }
  let mut sc = 1.0
  let mut ss = 1.0
  if x < 0.0 {
    x = -x
    ss = -1.0
  }
  if x > half_pi {
    x = pi - x
    sc = -1.0
  }
  let x2 = x * x
  let c = 1.0 - x2 * (0.5 - x2 * (1.0 / 24.0 - x2 * (1.0 / 720.0 - x2 / 40320.0)))
  let s = x * (1.0 - x2 * (1.0 / 6.0 - x2 * (1.0 / 120.0 - x2 * (1.0 / 5040.0 - x2 / 362880.0))))
  (sc * c, ss * s)
}

fn make_star_polygon(
  points : Int,
  cx : Double,
  cy : Double,
  r_outer : Double,
  r_inner : Double,
  rot : Double,
) -> Array[Pt2] {
  let poly : Array[Pt2] = []
  let total = points * 2
  let step = 6.283185307179586 / total.to_double()
  for i = 0; i < total; i = i + 1 {
    let r = if (i & 1) == 0 { r_outer } else { r_inner }
    let ang = rot + i.to_double() * step
    let (ca, sa) = cos_sin(ang)
    poly.push({ x: cx + r * ca, y: cy + r * sa })
  }
  poly
}

fn make_comb_polygon(
  teeth : Int,
  x0 : Double,
  y0 : Double,
  w : Double,
  h : Double,
) -> Array[Pt2] {
  let poly : Array[Pt2] = []
  poly.push({ x: x0, y: y0 })
  poly.push({ x: x0 + w, y: y0 })
  let step = w / (teeth * 2 - 1).to_double()
  let mut i = teeth * 2 - 1
  while i >= 0 {
    let x_right = x0 + (i + 1).to_double() * step
    let x_left = x0 + i.to_double() * step
    let y_top = if (i & 1) == 0 { y0 + h } else { y0 + h * 0.32 }
    poly.push({ x: x_right, y: y_top })
    poly.push({ x: x_left, y: y_top })
    i = i - 1
  }
  poly
}

fn make_self_intersecting_ribbon(n : Int, cx : Double, cy : Double, r : Double) -> Array[Pt2] {
  // Lissajous-like figure-8 self-intersecting polygon
  let poly : Array[Pt2] = []
  let step = 6.283185307179586 / n.to_double()
  for i = 0; i < n; i = i + 1 {
    let t = i.to_double() * step
    let (_, s1) = cos_sin(t)
    let (_, s2) = cos_sin(2.0 * t + 0.35)
    let (c3, _) = cos_sin(3.0 * t)
    poly.push({
      x: cx + r * (s1 + 0.28 * c3),
      y: cy + r * 0.85 * s2,
    })
  }
  poly
}

fn total_signed_area(contours : Array[Array[Pt2]]) -> Double {
  let mut area = 0.0
  for i = 0; i < contours.length(); i = i + 1 {
    area = area + poly_signed_area(contours[i])
  }
  area.abs()
}

fn hash_contours(h_in : UInt64, contours : Array[Array[Pt2]]) -> UInt64 {
  let mut h = fnv1a64_u64(h_in, contours.length().to_uint64())
  for i = 0; i < contours.length(); i = i + 1 {
    let c = contours[i]
    h = fnv1a64_u64(h, c.length().to_uint64())
    let a_q = (poly_signed_area(c).abs() * 100.0).to_int64()
    let p_q = (poly_perimeter(c) * 100.0).to_int64()
    h = fnv1a64_u64(h, a_q.reinterpret_as_uint64())
    h = fnv1a64_u64(h, p_q.reinterpret_as_uint64())
    for k = 0; k < c.length(); k = k + 1 {
      if (k & 3) == 0 {
        h = fnv1a64_u64(h, (c[k].x * 100.0).to_int64().reinterpret_as_uint64())
        h = fnv1a64_u64(h, (c[k].y * 100.0).to_int64().reinterpret_as_uint64())
      }
    }
  }
  h
}

fn run_simple_concave_pair(
  a : Array[Pt2],
  b : Array[Pt2],
  check_area : Bool,
) -> (Bool, UInt64) {
  let inter = greiner_hormann_clip(a, b, Intersection)
  let uni = greiner_hormann_clip(a, b, Union)
  let diff = greiner_hormann_clip(a, b, Difference)

  if check_area {
    let area_a = poly_signed_area(a).abs()
    let area_b = poly_signed_area(b).abs()
    let area_i = total_signed_area(inter)
    let area_u = total_signed_area(uni)
    let area_d = total_signed_area(diff)

    // Verify inclusion-exclusion & partition area identities
    if (area_u + area_i - (area_a + area_b)).abs() > 1.0e-2 * (area_a + area_b) {
      return (false, 0xDEAD0001UL)
    }
    if (area_d + area_i - area_a).abs() > 1.0e-2 * area_a {
      return (false, 0xDEAD0002UL)
    }
  }

  let mut h = 14695981039346656037UL
  h = hash_contours(h, inter)
  h = hash_contours(h, uni)
  h = hash_contours(h, diff)
  (true, h)
}

fn stage_stars() -> (Bool, UInt64) {
  let s1 = make_star_polygon(9, 100.0, 100.0, 85.0, 32.0, 0.21)
  let s2 = make_star_polygon(7, 128.0, 114.0, 78.0, 29.0, 0.77)
  run_simple_concave_pair(s1, s2, true)
}

fn stage_comb_vs_star() -> (Bool, UInt64) {
  let comb = make_comb_polygon(7, 20.0, 20.0, 160.0, 130.0)
  let star = make_star_polygon(8, 105.0, 95.0, 82.0, 34.0, 0.45)
  run_simple_concave_pair(comb, star, true)
}

fn stage_self_intersecting() -> (Bool, UInt64) {
  let ribbon = make_self_intersecting_ribbon(32, 110.0, 105.0, 80.0)
  let star = make_star_polygon(6, 122.0, 98.0, 75.0, 35.0, 0.12)
  run_simple_concave_pair(ribbon, star, false)
}

pub fn benchmark() -> UInt64 {
  let stages : FixedArray[() -> (Bool, UInt64)] = [
    stage_stars,
    stage_comb_vs_star,
    stage_self_intersecting,
  ]
  let mut acc = 14695981039346656037UL
  for i = 0; i < stages.length(); i = i + 1 {
    let f = stages[i]
    let (ok, digest) = f()
    if !ok {
      return digest
    }
    acc = fnv1a64_u64(acc, digest)
  }
  acc
}
