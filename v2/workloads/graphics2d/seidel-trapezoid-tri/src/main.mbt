fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

fn cos_pure(x_in : Double) -> Double {
  let pi = 3.14159265358979323846
  let two_pi = 6.28318530717958647692
  let mut x = x_in
  let turns = (x / two_pi).to_int64().to_double()
  x = x - turns * two_pi
  if x > pi { x = x - two_pi }
  if x < -pi { x = x + two_pi }
  let mut sign = 1.0
  if x > pi * 0.5 {
    x = pi - x
    sign = -1.0
  } else if x < -pi * 0.5 {
    x = -pi - x
    sign = -1.0
  }
  let x2 = x * x
  sign * (1.0 + x2 * (-0.5 + x2 * (0.041666667 + x2 * (-0.0013888889 + x2 * 0.000024801587))))
}

fn sin_pure(x : Double) -> Double {
  cos_pure(x - 1.5707963267948966)
}

fn make_star_polygon(n_points : Int, r_outer : Double, r_inner : Double) -> Array[Pt] {
  let pts : Array[Pt] = []
  let total = n_points * 2
  let step = 6.28318530717958647692 / total.to_double()
  for i = 0; i < total; i = i + 1 {
    let r = if (i % 2) == 0 { r_outer } else { r_inner }
    let ang = i.to_double() * step + 0.13
    pts.push({ x: 200.0 + r * cos_pure(ang), y: 200.0 + r * sin_pure(ang) })
  }
  pts
}

fn make_comb_polygon(teeth : Int) -> Array[Pt] {
  let pts : Array[Pt] = []
  pts.push({ x: 10.0, y: 10.0 })
  for i = 0; i < teeth; i = i + 1 {
    let bx = 20.0 + i.to_double() * 24.0
    let top_y = 140.0 + ((i * 19) % 40).to_double()
    pts.push({ x: bx, y: top_y })
    pts.push({ x: bx + 10.0, y: top_y + 3.0 })
    pts.push({ x: bx + 12.0, y: 35.0 + ((i * 7) % 15).to_double() })
    pts.push({ x: bx + 20.0, y: 38.0 + ((i * 11) % 15).to_double() })
  }
  pts.push({ x: 20.0 + teeth.to_double() * 24.0 + 10.0, y: 12.0 })
  pts
}

fn make_spiral_polygon(turns : Int) -> Array[Pt] {
  let pts : Array[Pt] = []
  let steps = turns * 12
  for i = 0; i < steps; i = i + 1 {
    let t = i.to_double() / steps.to_double()
    let ang = t * turns.to_double() * 6.28318530717958647692
    let r = 24.0 + t * 140.0
    pts.push({ x: 250.0 + r * cos_pure(ang), y: 250.0 + r * sin_pure(ang) })
  }
  for i = steps - 1; i >= 0; i = i - 1 {
    let t = i.to_double() / steps.to_double()
    let ang = t * turns.to_double() * 6.28318530717958647692
    let r = 14.0 + t * 140.0
    pts.push({ x: 250.0 + r * cos_pure(ang), y: 250.0 + r * sin_pure(ang) })
  }
  pts
}

pub fn benchmark() -> UInt64 {
  let polys : Array[(Array[Pt], UInt64)] = [
    (make_star_polygon(24, 175.0, 62.0), 0x243F6A8885A308D3UL),
    (make_comb_polygon(18), 0x13198A2E03707344UL),
    (make_spiral_polygon(3), 0xA4093822299F31D0UL),
    (make_star_polygon(36, 180.0, 95.0), 0x082EFA98EC4E6C89UL)
  ]

  let mut h = 14695981039346656037UL
  for p = 0; p < polys.length(); p = p + 1 {
    let (pts, seed) = polys[p]
    let ctx = build_seidel_trapezoidation(pts, seed)
    let tris = extract_triangles_from_traps(ctx)

    let expected_area = polygon_area(pts)
    let mut tri_sum = 0.0
    for i = 0; i < tris.length(); i = i + 1 {
      let t = tris[i]
      tri_sum = tri_sum + tri_area2(t.a, t.b, t.c).abs() * 0.5
    }
    if (tri_sum - expected_area).abs() > 1.0e-2 {
      return 0xDEAD0001UL | p.to_uint64()
    }

    h = fnv1a_u64(h, tris.length().to_uint64())
    h = fnv1a_u64(h, ctx.nodes.length().to_uint64())
    h = fnv1a_u64(h, (tri_sum * 1000.0).to_int64().reinterpret_as_uint64())
    for i = 0; i < tris.length(); i = i + 1 {
      let t = tris[i]
      h = fnv1a_u64(h, (t.a.x * 100.0).to_int64().reinterpret_as_uint64())
      h = fnv1a_u64(h, (t.a.y * 100.0).to_int64().reinterpret_as_uint64())
      h = fnv1a_u64(h, (t.b.x * 100.0).to_int64().reinterpret_as_uint64())
      h = fnv1a_u64(h, (t.c.x * 100.0).to_int64().reinterpret_as_uint64())
    }
  }
  h
}
