fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 29)
}

fn quant_f64(v : Double, scale : Double) -> UInt64 {
  (v * scale).round().to_int64().reinterpret_as_uint64()
}

pub fn benchmark() -> UInt64 {
  let scales = [1.05, 1.25, 1.50]
  let mut h = 0xcbf29ce484222325UL

  // 1. 2D Noisy Dumbbell + 2D Noisy 5-Arm Star
  let shapes_2d = [sample_noisy_bone_2d(), sample_noisy_star_2d()]
  for si = 0; si < shapes_2d.length(); si = si + 1 {
    let nodes = build_voronoi_medial_2d(shapes_2d[si])
    if nodes.length() < 20 {
      return 0xDEAD_4001UL
    }
    let mut prev_count = nodes.length() + 1
    for ki = 0; ki < scales.length(); ki = ki + 1 {
      let s = run_scale_axis_pruning(nodes, scales[ki], 0.14)
      if s.pruned_nodes == 0 || s.pruned_nodes > prev_count {
        return 0xDEAD_4002UL
      }
      prev_count = s.pruned_nodes
      h = fnv_mix(h, s.raw_nodes.to_uint64())
      h = fnv_mix(h, s.pruned_nodes.to_uint64())
      h = fnv_mix(h, s.edges.to_uint64())
      h = fnv_mix(h, s.leaves.to_uint64())
      h = fnv_mix(h, s.junctions.to_uint64())
      h = fnv_mix(h, quant_f64(s.total_length, 1.0e4))
      h = fnv_mix(h, quant_f64(s.mean_radius, 1.0e4))
      h = fnv_mix(h, s.coord_hash)
    }
  }

  // 2. 3D Sampled Peanut / Dumbbell Medial Axis
  let (pts3d, inside3d) = sample_peanut_3d()
  let nodes3d = build_voronoi_medial_3d(pts3d, inside3d)
  if nodes3d.length() < 10 {
    return 0xDEAD_4003UL
  }
  let mut prev3d = nodes3d.length() + 1
  for ki = 0; ki < scales.length(); ki = ki + 1 {
    let s = run_scale_axis_pruning(nodes3d, scales[ki], 0.12)
    if s.pruned_nodes == 0 || s.pruned_nodes > prev3d {
      return 0xDEAD_4004UL
    }
    prev3d = s.pruned_nodes
    h = fnv_mix(h, s.raw_nodes.to_uint64())
    h = fnv_mix(h, s.pruned_nodes.to_uint64())
    h = fnv_mix(h, s.edges.to_uint64())
    h = fnv_mix(h, quant_f64(s.total_length, 1.0e4))
    h = fnv_mix(h, quant_f64(s.mean_radius, 1.0e4))
    h = fnv_mix(h, s.coord_hash)
  }

  h
}
