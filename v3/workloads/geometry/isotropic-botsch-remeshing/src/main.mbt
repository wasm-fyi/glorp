fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 29)
}

fn quant_f64(v : Double, scale : Double) -> UInt64 {
  (v * scale).round().to_int64().reinterpret_as_uint64()
}

pub fn benchmark() -> UInt64 {
  let scenes = [build_warped_icosphere(), build_anisotropic_torus()]
  let mut h = 0xcbf29ce484222325UL

  for si = 0; si < scenes.length(); si = si + 1 {
    let sc = scenes[si]
    let ref_bvh = build_surface_bvh(sc.positions, sc.tris)
    let mesh = HalfEdgeMesh::from_indexed(sc.positions, sc.tris)

    let (_, _, _, e0, q_mean0, q_min0, _) = mesh.quality_stats()
    if e0 != sc.expected_euler {
      return 0xDEAD_3001UL
    }

    let (splits, collapses, flips) = remesh_botsch_kobbelt(
      mesh,
      ref_bvh,
      sc.target_len,
      4,
    )
    let (nv1, ne1, nf1, e1, q_mean1, q_min1, area1) = mesh.quality_stats()

    if e1 != sc.expected_euler {
      return 0xDEAD_3002UL
    }
    // Verify remesher genuinely improved triangle aspect ratios
    if q_mean1 <= q_mean0 || q_min1 <= q_min0 {
      return 0xDEAD_3003UL
    }

    h = fnv_mix(h, splits.to_uint64())
    h = fnv_mix(h, collapses.to_uint64())
    h = fnv_mix(h, flips.to_uint64())
    h = fnv_mix(h, nv1.to_uint64())
    h = fnv_mix(h, ne1.to_uint64())
    h = fnv_mix(h, nf1.to_uint64())
    h = fnv_mix(h, quant_f64(q_mean1, 1.0e5))
    h = fnv_mix(h, quant_f64(q_min1, 1.0e5))
    h = fnv_mix(h, quant_f64(area1, 1.0e4))

    for vi = 0; vi < mesh.vertices.length(); vi = vi + 1 {
      let v = mesh.vertices[vi]
      if v.alive {
        h = fnv_mix(h, quant_f64(v.pos.x, 1.0e4))
        h = fnv_mix(h, quant_f64(v.pos.y, 1.0e4))
        h = fnv_mix(h, quant_f64(v.pos.z, 1.0e4))
      }
    }
  }

  h
}
