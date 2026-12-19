fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

fn quant_f64(v : Double) -> UInt64 {
  let s = v * 10000.0
  let q = if s >= 0.0 { (s + 0.5).to_int64() } else { (s - 0.5).to_int64() }
  q.reinterpret_as_uint64()
}

fn hash_mesh(h_in : UInt64, mesh : MeshBuffer) -> UInt64 {
  let mut h = fnv1a_u64(h_in, mesh.vertices.length().to_uint64())
  h = fnv1a_u64(h, mesh.indices.length().to_uint64())
  for i = 0; i < mesh.vertices.length(); i = i + 1 {
    h = fnv1a_u64(h, quant_f64(mesh.vertices[i].x))
    h = fnv1a_u64(h, quant_f64(mesh.vertices[i].y))
  }
  for i = 0; i < mesh.indices.length(); i = i + 1 {
    h = fnv1a_u64(h, mesh.indices[i].to_uint64())
  }
  h = fnv1a_u64(h, quant_f64(mesh.total_area()))
  h
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  // 1. Self-intersecting 5-pointed pentagram star (NonZero vs EvenOdd)
  let star_cmds : Array[PathCmd] = [
    MoveTo({ x: 50.0, y: 5.0 }),
    LineTo({ x: 79.0, y: 95.0 }),
    LineTo({ x: 2.0, y: 39.0 }),
    LineTo({ x: 98.0, y: 39.0 }),
    LineTo({ x: 21.0, y: 95.0 }),
    Close,
  ]
  let star_subs = flatten_path(star_cmds, 0.1)
  let fill_nz = tessellate_fill(star_subs, NonZero)
  let fill_eo = tessellate_fill(star_subs, EvenOdd)
  if !fill_nz.verify() || !fill_eo.verify() {
    return 0xDEAD0001UL
  }
  // Pentagram inner pentagon is filled in NonZero, hollow in EvenOdd -> Area(NonZero) > Area(EvenOdd)
  if fill_nz.total_area() <= fill_eo.total_area() + 100.0 {
    return 0xDEAD0002UL
  }
  h = hash_mesh(h, fill_nz)
  h = hash_mesh(h, fill_eo)

  // 2. Curved figure-8 cubic ribbon inside an outer frame with hole
  let badge_cmds : Array[PathCmd] = [
    MoveTo({ x: 0.0, y: 0.0 }),
    LineTo({ x: 120.0, y: 0.0 }),
    LineTo({ x: 120.0, y: 120.0 }),
    LineTo({ x: 0.0, y: 120.0 }),
    Close,
    MoveTo({ x: 20.0, y: 60.0 }),
    CubicTo({ x: 20.0, y: 10.0 }, { x: 100.0, y: 110.0 }, { x: 100.0, y: 60.0 }),
    CubicTo({ x: 100.0, y: 10.0 }, { x: 20.0, y: 110.0 }, { x: 20.0, y: 60.0 }),
    Close,
  ]
  let badge_subs = flatten_path(badge_cmds, 0.25)
  let badge_fill = tessellate_fill(badge_subs, EvenOdd)
  if !badge_fill.verify() || badge_fill.total_area() <= 8000.0 {
    return 0xDEAD0003UL
  }
  h = hash_mesh(h, badge_fill)

  // 3. Thick strokes with Butt+Miter, Square+Bevel, Round+Round across curves & acute hairpins
  let stroke_cmds : Array[PathCmd] = [
    MoveTo({ x: 10.0, y: 80.0 }),
    LineTo({ x: 45.0, y: 12.0 }),
    LineTo({ x: 60.0, y: 82.0 }), // acute hairpin triggers miter limit
    QuadTo({ x: 95.0, y: 10.0 }, { x: 130.0, y: 75.0 }),
    CubicTo({ x: 150.0, y: 115.0 }, { x: 180.0, y: 15.0 }, { x: 210.0, y: 60.0 }),
  ]
  let stroke_subs = flatten_path(stroke_cmds, 0.2)

  let s_miter = tessellate_stroke(stroke_subs, { width: 8.0, cap: Butt, join: Miter(2.5) })
  let s_bevel = tessellate_stroke(stroke_subs, { width: 8.0, cap: Square, join: Bevel })
  let s_round = tessellate_stroke(stroke_subs, { width: 8.0, cap: Round, join: Round })
  let s_closed = tessellate_stroke(star_subs, { width: 4.5, cap: Butt, join: Round })

  if !s_miter.verify() || !s_bevel.verify() || !s_round.verify() || !s_closed.verify() {
    return 0xDEAD0004UL
  }
  h = hash_mesh(h, s_miter)
  h = hash_mesh(h, s_bevel)
  h = hash_mesh(h, s_round)
  h = hash_mesh(h, s_closed)

  h
}
