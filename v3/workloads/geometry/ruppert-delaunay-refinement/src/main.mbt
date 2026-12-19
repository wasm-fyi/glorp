fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 29)
}

fn hash_f64_q(h : UInt64, x : Double) -> UInt64 {
  let q = (x * 10000.0).round().to_int64()
  fnv_mix(h, q.reinterpret_as_uint64())
}

fn build_pslg_mesh(
  rings : Array[Array[(Double, Double)]],
  internal_segs : Array[((Double, Double), (Double, Double))],
  hole_seeds : Array[(Double, Double)],
) -> Mesh {
  let mut min_x = 1.0e18
  let mut min_y = 1.0e18
  let mut max_x = -1.0e18
  let mut max_y = -1.0e18
  for r = 0; r < rings.length(); r = r + 1 {
    let ring = rings[r]
    for i = 0; i < ring.length(); i = i + 1 {
      let (x, y) = ring[i]
      if x < min_x { min_x = x }
      if y < min_y { min_y = y }
      if x > max_x { max_x = x }
      if y > max_y { max_y = y }
    }
  }
  for i = 0; i < internal_segs.length(); i = i + 1 {
    let ((x0, y0), (x1, y1)) = internal_segs[i]
    if x0 < min_x { min_x = x0 }
    if y0 < min_y { min_y = y0 }
    if x0 > max_x { max_x = x0 }
    if y0 > max_y { max_y = y0 }
    if x1 < min_x { min_x = x1 }
    if y1 < min_y { min_y = y1 }
    if x1 > max_x { max_x = x1 }
    if y1 > max_y { max_y = y1 }
  }

  let mesh = Mesh::new(min_x, min_y, max_x, max_y)
  let ring_verts : Array[Array[Vertex]] = []
  for r = 0; r < rings.length(); r = r + 1 {
    let ring = rings[r]
    let vs : Array[Vertex] = []
    for i = 0; i < ring.length(); i = i + 1 {
      let touched : Array[Face] = []
      let new_segs : Array[Segment] = []
      let v = mesh.insert_point(ring[i].0, ring[i].1, touched, new_segs)
      vs.push(v)
    }
    ring_verts.push(vs)
  }

  let seg_pairs : Array[(Vertex, Vertex)] = []
  for i = 0; i < internal_segs.length(); i = i + 1 {
    let ((x0, y0), (x1, y1)) = internal_segs[i]
    let t0 : Array[Face] = []
    let ns0 : Array[Segment] = []
    let va = mesh.insert_point(x0, y0, t0, ns0)
    let t1 : Array[Face] = []
    let ns1 : Array[Segment] = []
    let vb = mesh.insert_point(x1, y1, t1, ns1)
    seg_pairs.push((va, vb))
  }

  for r = 0; r < ring_verts.length(); r = r + 1 {
    let vs = ring_verts[r]
    let n = vs.length()
    for i = 0; i < n; i = i + 1 {
      mesh.insert_constrained_segment(vs[i], vs[(i + 1) % n])
    }
  }
  for i = 0; i < seg_pairs.length(); i = i + 1 {
    mesh.insert_constrained_segment(seg_pairs[i].0, seg_pairs[i].1)
  }

  mesh.classify_exterior_and_holes(hole_seeds)
  mesh
}

fn hash_mesh_and_stats(
  h_in : UInt64,
  mesh : Mesh,
  stats : RuppertStats,
) -> UInt64 {
  let mut h = fnv_mix(h_in, stats.vertices.to_uint64())
  h = fnv_mix(h, stats.interior_faces.to_uint64())
  h = fnv_mix(h, stats.subsegments.to_uint64())
  h = fnv_mix(h, stats.seg_splits.to_uint64())
  h = fnv_mix(h, stats.circum_inserts.to_uint64())
  h = fnv_mix(h, stats.encroached_aborts.to_uint64())
  h = hash_f64_q(h, stats.min_sin2)

  for i = 0; i < mesh.faces.length(); i = i + 1 {
    let f = mesh.faces[i]
    if f.alive && !f.is_exterior {
      let (v0, v1, v2) = face_verts(f)
      h = fnv_mix(h, v0.id.to_uint64())
      h = fnv_mix(h, v1.id.to_uint64())
      h = fnv_mix(h, v2.id.to_uint64())
      h = hash_f64_q(h, v0.x + v1.x + v2.x)
      h = hash_f64_q(h, v0.y + v1.y + v2.y)
    }
  }
  h
}

/// Case 1: L-shaped plate with polygonal hole and internal baffle segment
fn case_l_bracket() -> (Mesh, RuppertStats) {
  let outer : Array[(Double, Double)] = [
    (0.0, 0.0),
    (120.0, 0.0),
    (120.0, 36.0),
    (42.0, 36.0),
    (42.0, 110.0),
    (0.0, 110.0),
  ]
  // Octagonal hole inside horizontal arm
  let hole : Array[(Double, Double)] = []
  let cx = 82.0
  let cy = 18.0
  let r = 8.5
  for i = 0; i < 8; i = i + 1 {
    let a = 2.0 * @math.PI * i.to_double() / 8.0
    hole.push((cx + r * @math.cos(a), cy + r * @math.sin(a)))
  }
  let internal = [((18.0, 48.0), (18.0, 92.0)), ((56.0, 8.0), (56.0, 26.0))]
  let mesh = build_pslg_mesh([outer, hole], internal, [(cx, cy)])
  let stats = run_ruppert(mesh, 1.25, 110.0, 650)
  (mesh, stats)
}

/// Case 2: Wind tunnel channel with cambered foil obstacle and wake splitter
fn case_wind_tunnel() -> (Mesh, RuppertStats) {
  let tunnel : Array[(Double, Double)] = [
    (-40.0, -35.0),
    (140.0, -35.0),
    (140.0, 35.0),
    (-40.0, 35.0),
  ]
  // 12-gon cambered foil
  let foil : Array[(Double, Double)] = []
  let n = 12
  for i = 0; i < n; i = i + 1 {
    let t = 2.0 * @math.PI * i.to_double() / n.to_double()
    let x = 20.0 * @math.cos(t) + 12.0
    let y = 6.5 * @math.sin(t) + 2.2 * @math.cos(t)
    foil.push((x, y))
  }
  let internal = [((36.0, 0.0), (95.0, 0.0)), ((-20.0, -18.0), (10.0, -18.0))]
  let mesh = build_pslg_mesh([tunnel, foil], internal, [(12.0, 0.0)])
  let stats = run_ruppert(mesh, 1.25, 95.0, 750)
  (mesh, stats)
}

/// Case 3: Non-convex star-notched gear housing with two asymmetric holes
fn case_gear_plate() -> (Mesh, RuppertStats) {
  let outer : Array[(Double, Double)] = []
  let teeth = 10
  for i = 0; i < teeth * 2; i = i + 1 {
    let a = @math.PI * i.to_double() / teeth.to_double()
    let rad = if i % 2 == 0 { 64.0 } else { 44.0 }
    outer.push((rad * @math.cos(a), rad * @math.sin(a)))
  }
  let hole1 : Array[(Double, Double)] = [
    (-22.0, -10.0),
    (-8.0, -10.0),
    (-8.0, 12.0),
    (-22.0, 12.0),
  ]
  let hole2 : Array[(Double, Double)] = [
    (12.0, -14.0),
    (28.0, -6.0),
    (20.0, 14.0),
    (8.0, 8.0),
  ]
  let mesh = build_pslg_mesh(
    [outer, hole1, hole2],
    [],
    [(-15.0, 1.0), (18.0, 1.0)],
  )
  let stats = run_ruppert(mesh, 1.25, 85.0, 700)
  (mesh, stats)
}

pub fn benchmark() -> UInt64 {
  let (m1, s1) = case_l_bracket()
  let (m2, s2) = case_wind_tunnel()
  let (m3, s3) = case_gear_plate()

  if s1.interior_faces < 80 || s2.interior_faces < 80 || s3.interior_faces < 80 {
    return 0UL
  }
  if s1.min_sin2 <= 0.0 || s2.min_sin2 <= 0.0 || s3.min_sin2 <= 0.0 {
    return 0UL
  }

  let mut h = 14695981039346656037UL
  h = hash_mesh_and_stats(h, m1, s1)
  h = hash_mesh_and_stats(h, m2, s2)
  h = hash_mesh_and_stats(h, m3, s3)
  h
}
