// Catmull-Clark Quad-Mesh Subdivision + Semi-Sharp Creases & Limit Surface Evaluator.

fn run_subdiv_levels(base : HalfEdgeMesh, levels : Int) -> Array[HalfEdgeMesh] {
  let history : Array[HalfEdgeMesh] = [base]
  let mut cur = base
  for _lv = 0; _lv < levels; _lv = _lv + 1 {
    cur = subdivide_catmull_clark(cur)
    history.push(cur)
  }
  history
}

fn probe_topology_invariance(
  history : Array[HalfEdgeMesh],
  limit : LimitSummary,
  expected_chi : Int
) -> (Bool, UInt64) {
  let mut h = 14695981039346656037UL
  let mut ok = true
  for i = 0; i < history.length(); i = i + 1 {
    let m = history[i]
    let chi = m.euler_characteristic()
    if chi != expected_chi {
      ok = false
    }
    h = fnv1a64_u64(h, m.verts.length().to_uint64())
    h = fnv1a64_u64(h, m.edges.length().to_uint64())
    h = fnv1a64_u64(h, m.faces.length().to_uint64())
    h = fnv1a64_u64(h, chi.to_uint64())
    if i > 0 {
      // Every subdivided face must be a quad (degree 4)
      for f = 0; f < m.faces.length(); f = f + 1 {
        if m.faces[f].degree != 4 {
          ok = false
        }
      }
    }
  }
  h = fnv1a64_u64(h, (limit.avg_valence * 1000.0).to_int().to_uint64())
  (ok, h)
}

fn probe_limit_geometry(
  history : Array[HalfEdgeMesh],
  limit : LimitSummary,
  _expected_chi : Int
) -> (Bool, UInt64) {
  let final_mesh = history[history.length() - 1]
  let mut h = 0xCBF29CE484222325UL
  let mut max_dev = 0.0
  for i = 0; i < final_mesh.verts.length(); i = i + 1 {
    let dev = limit.limit_positions[i].sub(final_mesh.verts[i].pos).len()
    if dev > max_dev {
      max_dev = dev
    }
    h = fnv1a64_vec3(h, limit.limit_positions[i])
    h = fnv1a64_vec3(h, limit.limit_normals[i])
  }
  h = fnv1a64_u64(h, clamp_d(limit.surface_area * 1000.0, 0.0, 1.0e9).to_int().to_uint64())
  h = fnv1a64_u64(h, clamp_d(limit.signed_volume * 1000.0, -1.0e9, 1.0e9).to_int().to_uint64())

  // Exercise sign-extension (Int -> Byte/Int64) + saturating float-to-int
  let tag = ((final_mesh.verts.length() % 200) - 100)
  h = fnv1a64_u64(h, tag.to_int64().reinterpret_as_uint64())

  let ok = limit.surface_area > 1.0 && max_dev < 0.25
  (ok, h)
}

pub fn benchmark() -> UInt64 {
  let l_creased = build_cuboid_with_creases(2.4)
  let l_smooth = build_cuboid_with_creases(0.0)
  let torus = build_torus_cage(8, 6, 2.2, 0.75)
  let saddle = build_open_saddle_shell(4, 4)

  // 3 levels of Catmull-Clark subdivision on each control cage
  let h_l_creased = run_subdiv_levels(l_creased, 3)
  let h_l_smooth = run_subdiv_levels(l_smooth, 3)
  let h_torus = run_subdiv_levels(torus, 3)
  let h_saddle = run_subdiv_levels(saddle, 3)

  let lim_l_creased = evaluate_limit_surface(h_l_creased[3])
  let lim_l_smooth = evaluate_limit_surface(h_l_smooth[3])
  let lim_torus = evaluate_limit_surface(h_torus[3])
  let lim_saddle = evaluate_limit_surface(h_saddle[3])

  // Verify creased mesh preserves more volume than smooth uncreased mesh
  if lim_l_creased.signed_volume <= lim_l_smooth.signed_volume {
    return 0xDEAD0010UL
  }

  // Indirect funcref dispatch table (Wasm 2.0 reference-types + multi-value)
  let probes : FixedArray[(Array[HalfEdgeMesh], LimitSummary, Int) -> (Bool, UInt64)] = [
    probe_topology_invariance,
    probe_limit_geometry,
  ]

  let mut acc = 14695981039346656037UL
  let histories = [h_l_creased, h_l_smooth, h_torus, h_saddle]
  let limits = [lim_l_creased, lim_l_smooth, lim_torus, lim_saddle]
  let expected_chis = [2, 2, 0, 1]

  for c = 0; c < 4; c = c + 1 {
    for p = 0; p < probes.length(); p = p + 1 {
      let f = probes[p]
      let (ok, digest) = f(histories[c], limits[c], expected_chis[c])
      if !ok {
        return 0xDEAD0001UL + (c * 16 + p).to_uint64()
      }
      acc = fnv1a64_u64(acc, digest)
    }
  }
  acc
}
