fn fnv1a64(h_in : UInt64, v : UInt64) -> UInt64 {
  let mut h = h_in
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    h = (h ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  h
}

fn poly_area(poly : Array[Pt2]) -> Double {
  let n = poly.length()
  let mut s = 0L
  for i = 0; i < n; i = i + 1 {
    let j = (i + 1) % n
    s = s + cross_i64(poly[i].x, poly[i].y, poly[j].x, poly[j].y)
  }
  s.to_double() * 0.5
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  // Case 1: L-shape + Unit Square (exact area = 21.0)
  let l_poly : Array[Pt2] = [
    { x: 0L, y: 0L }, { x: 4L, y: 0L }, { x: 4L, y: 2L },
    { x: 2L, y: 2L }, { x: 2L, y: 4L }, { x: 0L, y: 4L },
  ]
  let sq : Array[Pt2] = [
    { x: 0L, y: 0L }, { x: 1L, y: 0L }, { x: 1L, y: 1L }, { x: 0L, y: 1L },
  ]
  let r1 = extract_minkowski_faces(compute_convolution(l_poly, sq))
  if !r1.winding_consistent || (r1.positive_area - 21.0).abs() > 1.0e-6 {
    return 0xDEAD0001UL
  }

  // Case 2: L-shape + L-shape (exact area = 52.0)
  let r2 = extract_minkowski_faces(compute_convolution(l_poly, l_poly))
  if !r2.winding_consistent || (r2.positive_area - 52.0).abs() > 1.0e-6 {
    return 0xDEAD0002UL
  }

  // Case 3: C-shape with inward lips (gap y in [3,7]) + vertical bar [0,1]x[0,5]
  // The bar bridges the mouth of the C, enclosing a genuine interior hole [3,8]x[7,8]!
  let c_lip : Array[Pt2] = [
    { x: 0L, y: 0L }, { x: 10L, y: 0L }, { x: 10L, y: 10L }, { x: 0L, y: 10L },
    { x: 0L, y: 7L }, { x: 2L, y: 7L }, { x: 2L, y: 8L }, { x: 8L, y: 8L },
    { x: 8L, y: 2L }, { x: 2L, y: 2L }, { x: 2L, y: 3L }, { x: 0L, y: 3L },
  ]
  let bar : Array[Pt2] = [
    { x: 0L, y: 0L }, { x: 1L, y: 0L }, { x: 1L, y: 5L }, { x: 0L, y: 5L },
  ]
  let r3 = extract_minkowski_faces(compute_convolution(c_lip, bar))
  // Outer bbox is [0,11]x[0,15] (area 165) minus hole [3,8]x[7,8] (area 5) = 160.0!
  if !r3.winding_consistent || r3.hole_cycles < 1 || (r3.positive_area - 160.0).abs() > 1.0e-6 {
    return 0xDEAD0003UL
  }

  // Case 4: Non-convex 6-pointed star + comb polygon
  let star : Array[Pt2] = [
    { x: 0L, y: -12L }, { x: 4L, y: -4L }, { x: 12L, y: -4L }, { x: 6L, y: 2L },
    { x: 10L, y: 10L }, { x: 0L, y: 5L }, { x: -10L, y: 10L }, { x: -6L, y: 2L },
    { x: -12L, y: -4L }, { x: -4L, y: -4L },
  ]
  let comb : Array[Pt2] = [
    { x: 0L, y: 0L }, { x: 14L, y: 0L }, { x: 14L, y: 6L }, { x: 10L, y: 6L },
    { x: 10L, y: 2L }, { x: 8L, y: 2L }, { x: 8L, y: 6L }, { x: 6L, y: 6L },
    { x: 6L, y: 2L }, { x: 4L, y: 2L }, { x: 4L, y: 6L }, { x: 0L, y: 6L },
  ]
  let r4 = extract_minkowski_faces(compute_convolution(star, comb))
  if !r4.winding_consistent || r4.positive_area <= poly_area(star) + poly_area(comb) {
    return 0xDEAD0004UL
  }

  // Case 5: Two rotated convex polygons (hexagon + pentagon) -> exact Minkowski sum area > area(P)+area(Q)
  let hex : Array[Pt2] = [
    { x: 10L, y: 0L }, { x: 5L, y: 9L }, { x: -5L, y: 9L },
    { x: -10L, y: 0L }, { x: -5L, y: -9L }, { x: 5L, y: -9L },
  ]
  let pent : Array[Pt2] = [
    { x: 8L, y: 0L }, { x: 2L, y: 8L }, { x: -7L, y: 5L },
    { x: -7L, y: -5L }, { x: 2L, y: -8L },
  ]
  let r5 = extract_minkowski_faces(compute_convolution(hex, pent))
  if !r5.winding_consistent || r5.hole_cycles != 0 || r5.positive_area <= poly_area(hex) + poly_area(pent) {
    return 0xDEAD0005UL
  }

  let results = [r1, r2, r3, r4, r5]
  for i = 0; i < results.length(); i = i + 1 {
    let r = results[i]
    h = fnv1a64(h, r.outer_edges.to_uint64())
    h = fnv1a64(h, r.hole_cycles.to_uint64())
    h = fnv1a64(h, r.num_vertices.to_uint64())
    h = fnv1a64(h, (r.positive_area * 1024.0).to_int64().reinterpret_as_uint64())
  }

  h
}
