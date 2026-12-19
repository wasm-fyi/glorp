fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 29)
}

fn hash_rings(h_in : UInt64, rings : Array[Array[IPoint]]) -> UInt64 {
  let mut h = fnv_mix(h_in, rings.length().to_uint64())
  let mut total_area2 = 0L
  for i = 0; i < rings.length(); i = i + 1 {
    let r = rings[i]
    h = fnv_mix(h, r.length().to_uint64())
    total_area2 += poly_signed_area2(r)
    for j = 0; j < r.length(); j = j + 1 {
      h = fnv_mix(h, r[j].x.reinterpret_as_uint64())
      h = fnv_mix(h, r[j].y.reinterpret_as_uint64())
    }
  }
  fnv_mix(h, total_area2.reinterpret_as_uint64())
}

fn run_boolean_op(
  subj : Array[Array[IPoint]],
  clip : Array[Array[IPoint]],
  op : ClipType,
) -> Array[Array[IPoint]] raise ClipError {
  let vc = VattiClipper::new(op, EvenOdd)
  for i = 0; i < subj.length(); i = i + 1 {
    vc.add_polygon(subj[i], Subject)
  }
  for i = 0; i < clip.length(); i = i + 1 {
    vc.add_polygon(clip[i], Clip)
  }
  vc.execute()
}

fn make_star_poly(cx : Int64, cy : Int64, r_out : Double, r_in : Double, pts : Int, phase : Double) -> Array[IPoint] {
  let ring : Array[IPoint] = []
  for i = 0; i < pts * 2; i = i + 1 {
    let a = phase + @math.PI * i.to_double() / pts.to_double()
    let r = if i % 2 == 0 { r_out } else { r_in }
    ring.push(
      ipoint(
        cx + (r * @math.cos(a)).round().to_int64(),
        cy + (r * @math.sin(a)).round().to_int64(),
      ),
    )
  }
  ring
}

fn make_comb_poly(x0 : Int64, y0 : Int64) -> Array[IPoint] {
  [
    ipoint(x0, y0),
    ipoint(x0 + 4000L, y0),
    ipoint(x0 + 4000L, y0 + 3200L),
    ipoint(x0 + 3100L, y0 + 3200L),
    ipoint(x0 + 3100L, y0 + 1100L),
    ipoint(x0 + 2300L, y0 + 1100L),
    ipoint(x0 + 2300L, y0 + 3200L),
    ipoint(x0 + 1500L, y0 + 3200L),
    ipoint(x0 + 1500L, y0 + 1100L),
    ipoint(x0 + 800L, y0 + 1100L),
    ipoint(x0 + 800L, y0 + 3200L),
    ipoint(x0, y0 + 3200L),
  ]
}

fn total_abs_area2(rings : Array[Array[IPoint]]) -> Int64 {
  let mut s = 0L
  for i = 0; i < rings.length(); i = i + 1 {
    s += poly_signed_area2(rings[i])
  }
  s
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL
  try {
    // 1. Overlapping star + notched comb with hole
    let subj1 = [
      make_star_poly(2200L, 2000L, 1900.0, 920.0, 7, 0.13),
      // CW hole inside star
      [
        ipoint(1900L, 1750L),
        ipoint(1900L, 2250L),
        ipoint(2500L, 2250L),
        ipoint(2500L, 1750L),
      ],
    ]
    let clip1 = [make_comb_poly(600L, 400L)]

    let u1 = run_boolean_op(subj1, clip1, Union)
    let i1 = run_boolean_op(subj1, clip1, Intersection)
    let d1 = run_boolean_op(subj1, clip1, Difference)
    let x1 = run_boolean_op(subj1, clip1, Xor)

    if u1.length() == 0 || i1.length() == 0 || d1.length() == 0 || x1.length() == 0 {
      return 0x1001UL | ((u1.length().to_uint64() & 0xffUL) << 16) | ((i1.length().to_uint64() & 0xffUL) << 24) | ((d1.length().to_uint64() & 0xffUL) << 32) | ((x1.length().to_uint64() & 0xffUL) << 40)
    }

    // Inclusion-exclusion signed area conservation check: Area(U) + Area(I) == Area(A) + Area(B)
    let area_a = total_abs_area2(subj1)
    let area_b = total_abs_area2(clip1)
    let area_u = total_abs_area2(u1)
    let area_i = total_abs_area2(i1)
    let area_d = total_abs_area2(d1)
    let area_x = total_abs_area2(x1)
    if (area_u + area_i - (area_a + area_b)).abs() > 20000L {
      return (area_u + area_i - (area_a + area_b)).reinterpret_as_uint64()
    }
    if (area_d + area_i - area_a).abs() > 20000L {
      return 0x1003UL
    }
    if (area_x - (area_u - area_i)).abs() > 20000L {
      return 0x1004UL
    }

    h = hash_rings(h, u1)
    h = hash_rings(h, i1)
    h = hash_rings(h, d1)
    h = hash_rings(h, x1)

    // 2. Two rotated 9-point stars boolean ops
    let s2 = [make_star_poly(0L, 0L, 2500.0, 1100.0, 9, 0.05)]
    let c2 = [make_star_poly(450L, 300L, 2400.0, 1050.0, 9, 0.31)]
    let u2 = run_boolean_op(s2, c2, Union)
    let i2 = run_boolean_op(s2, c2, Intersection)
    if u2.length() == 0 || i2.length() == 0 {
      return 0x1005UL
    }
    h = hash_rings(h, u2)
    h = hash_rings(h, i2)

    // 3. Minkowski polygon offset + self-intersection cleanup
    let off_pos = offset_polygon(make_comb_poly(0L, 0L), 320.0, 2.5)
    let off_neg = offset_polygon(make_star_poly(0L, 0L, 2500.0, 1100.0, 7, 0.1), -220.0, 2.0)
    if off_pos.length() == 0 || off_neg.length() == 0 {
      return 0x1006UL
    }
    h = hash_rings(h, off_pos)
    h = hash_rings(h, off_neg)

    // Verify exception path on degenerate polygon is cleanly handled
    try {
      let _ = offset_polygon([ipoint(0L, 0L), ipoint(10L, 0L)], 50.0, 2.0)
      return 0x1007UL
    } catch {
      DegenerateRing => h = fnv_mix(h, 0x9e3779b9UL)
      ScanbeamOverflow => return 0x1008UL
    }
    h
  } catch {
    _ => 0x1009UL
  }
}
