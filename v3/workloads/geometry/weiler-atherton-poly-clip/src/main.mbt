fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 29)
}

fn hash_f64_q(h : UInt64, x : Double) -> UInt64 {
  let q = (x * 100000.0).round().to_int64()
  fnv_mix(h, q.reinterpret_as_uint64())
}

fn total_signed_area(rings : Array[Array[Pt2]]) -> Double {
  let mut s = 0.0
  for i = 0; i < rings.length(); i = i + 1 {
    s += signed_area(rings[i])
  }
  s
}

fn hash_poly(h_in : UInt64, rings : Array[Array[Pt2]]) -> UInt64 {
  let mut h = fnv_mix(h_in, rings.length().to_uint64())
  h = hash_f64_q(h, total_signed_area(rings))
  for r = 0; r < rings.length(); r = r + 1 {
    let ring = rings[r]
    h = fnv_mix(h, ring.length().to_uint64())
    for i = 0; i < ring.length(); i = i + 1 {
      h = hash_f64_q(h, ring[i].x)
      h = hash_f64_q(h, ring[i].y)
    }
  }
  h
}

/// Concave C-bracket with internal diamond island
fn make_c_subject() -> Array[Array[Pt2]] {
  let outer = [
    pt2(-12.0, -10.0),
    pt2(12.0, -10.0),
    pt2(12.0, -3.5),
    pt2(-2.5, -3.5),
    pt2(-2.5, 3.5),
    pt2(12.0, 3.5),
    pt2(12.0, 10.0),
    pt2(-12.0, 10.0),
  ]
  // Inner diamond hole inside left spine of C
  let island = [
    pt2(-7.5, -4.0),
    pt2(-10.0, 0.0),
    pt2(-7.5, 4.0),
    pt2(-5.0, 0.0),
  ]
  [outer, island]
}

/// Concave U-shaped clipper rotated slightly via non-axis-aligned coordinates
fn make_u_clipper() -> Array[Array[Pt2]] {
  let outer = [
    pt2(-15.0, -7.0),
    pt2(8.0, -7.0),
    pt2(8.0, 7.5),
    pt2(2.0, 7.5),
    pt2(2.0, -1.5),
    pt2(-4.5, -1.5),
    pt2(-4.5, 7.5),
    pt2(-15.0, 7.5),
  ]
  [outer]
}

/// Star polygon with 7 points
fn make_star_poly(
  cx : Double,
  cy : Double,
  r_out : Double,
  r_in : Double,
  pts : Int,
  phase : Double,
) -> Array[Pt2] {
  let ring : Array[Pt2] = []
  for i = 0; i < pts * 2; i = i + 1 {
    let a = phase + @math.PI * i.to_double() / pts.to_double()
    let r = if i % 2 == 0 { r_out } else { r_in }
    ring.push(pt2(cx + r * @math.cos(a), cy + r * @math.sin(a)))
  }
  ring
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  // Case 1: Concave C-bracket with diamond island vs concave U-clipper
  let subj1 = make_c_subject()
  let clip1 = make_u_clipper()
  let inter1 = weiler_atherton_clip(subj1, clip1, Intersection)
  let union1 = weiler_atherton_clip(subj1, clip1, Union)
  let diff1 = weiler_atherton_clip(subj1, clip1, Difference)

  if inter1.length() == 0 || union1.length() == 0 || diff1.length() == 0 {
    return 0UL
  }
  let a_s1 = total_signed_area(subj1)
  let a_c1 = total_signed_area(clip1)
  let a_i1 = total_signed_area(inter1)
  let a_u1 = total_signed_area(union1)
  let a_d1 = total_signed_area(diff1)
  if (a_i1 + a_d1 - a_s1).abs() > 1.0e-4 ||
    (a_u1 + a_i1 - (a_s1 + a_c1)).abs() > 1.0e-4 {
    return 0UL
  }
  h = hash_poly(h, inter1)
  h = hash_poly(h, union1)
  h = hash_poly(h, diff1)

  // Case 2: Concave star with concentric inner hole vs shifted star window
  let subj2 = [
    make_star_poly(0.0, 0.0, 14.0, 6.2, 7, 0.11),
    ensure_orientation(make_star_poly(0.0, 0.0, 3.8, 2.2, 5, 0.2), false),
  ]
  let clip2 = [make_star_poly(2.3, 1.4, 12.5, 5.4, 6, 0.37)]
  let inter2 = weiler_atherton_clip(subj2, clip2, Intersection)
  let union2 = weiler_atherton_clip(subj2, clip2, Union)
  let diff2 = weiler_atherton_clip(subj2, clip2, Difference)

  if inter2.length() == 0 || union2.length() == 0 || diff2.length() == 0 {
    return 0UL
  }
  let a_s2 = total_signed_area(subj2)
  let a_c2 = total_signed_area(clip2)
  let a_i2 = total_signed_area(inter2)
  let a_u2 = total_signed_area(union2)
  let a_d2 = total_signed_area(diff2)
  if (a_i2 + a_d2 - a_s2).abs() > 1.0e-4 ||
    (a_u2 + a_i2 - (a_s2 + a_c2)).abs() > 1.0e-4 {
    return 0UL
  }
  h = hash_poly(h, inter2)
  h = hash_poly(h, union2)
  h = hash_poly(h, diff2)

  // Case 3: Contained island ring (no intersections with clipper)
  let subj3 = [
    make_star_poly(0.0, 0.0, 18.0, 14.0, 8, 0.07),
    [pt2(-2.0, -2.0), pt2(-2.0, 2.0), pt2(2.0, 2.0), pt2(2.0, -2.0)],
  ]
  let clip3 = [[pt2(-6.0, -6.0), pt2(6.0, -6.0), pt2(6.0, 6.0), pt2(-6.0, 6.0)]]
  let diff3 = weiler_atherton_clip(subj3, clip3, Difference)
  if diff3.length() == 0 {
    return 0UL
  }
  h = hash_poly(h, diff3)
  h
}
