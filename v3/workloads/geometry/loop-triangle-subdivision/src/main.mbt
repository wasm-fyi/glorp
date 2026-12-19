fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 29)
}

fn quant_f64(v : Double, scale : Double) -> UInt64 {
  (v * scale).round().to_int64().reinterpret_as_uint64()
}

pub fn benchmark() -> UInt64 {
  let specs = [
    build_icosahedron(),
    build_torus_cage(),
    build_open_saddle_patch(),
    build_open_sleeve(),
  ]

  let mut h = 0xcbf29ce484222325UL

  for si = 0; si < specs.length(); si = si + 1 {
    let sp = specs[si]
    let mut mesh = HalfEdgeMesh::from_indexed(sp.positions, sp.tris)
    let f0 = sp.tris.length()
    let b0 = mesh.boundary_count()

    if sp.closed && b0 != 0 {
      return 0xDEAD_2001UL
    }
    if !sp.closed && b0 == 0 {
      return 0xDEAD_2002UL
    }

    // Subdivide 3 levels (4^3 = 64x face count)
    for lvl = 1; lvl <= 3; lvl = lvl + 1 {
      mesh = subdivide_loop(mesh)
      let (nv, ne, nf, euler, area, mean_dih) = mesh.metrics()
      let b_cnt = mesh.boundary_count()
      let expected_f = f0 * (1 << (2 * lvl))
      let expected_b = b0 * (1 << lvl)
      if nf != expected_f || euler != sp.expected_euler || b_cnt != expected_b {
        return 0xDEAD_2003UL
      }
      h = fnv_mix(h, nv.to_uint64())
      h = fnv_mix(h, ne.to_uint64())
      h = fnv_mix(h, nf.to_uint64())
      h = fnv_mix(h, b_cnt.to_uint64())
      h = fnv_mix(h, quant_f64(area, 1.0e4))
      h = fnv_mix(h, quant_f64(mean_dih, 1.0e5))
    }

    // Evaluate exact Loop limit surface positions & tangent normals
    let (lim_pos, lim_nrm) = evaluate_limit_surface(mesh)
    for vi = 0; vi < lim_pos.length(); vi = vi + 1 {
      let p = lim_pos[vi]
      let n = lim_nrm[vi]
      h = fnv_mix(h, quant_f64(p.x, 1.0e4))
      h = fnv_mix(h, quant_f64(p.y, 1.0e4))
      h = fnv_mix(h, quant_f64(p.z, 1.0e4))
      h = fnv_mix(h, quant_f64(n.x + n.y * 2.0 + n.z * 3.0, 1.0e4))
    }
  }

  h
}
