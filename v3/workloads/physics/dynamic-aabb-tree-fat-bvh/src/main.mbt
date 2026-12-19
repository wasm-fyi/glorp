// ============================================================================
// Dynamic AABB Tree (Erin Catto Fat-Margin BVH) - Benchmark Entrypoint
// Pure, idempotent, zero imports, Wasm 3.0 GC + typed function references.
// ============================================================================

fn hash_mix(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 29)
}

fn quantize_f64(x : Double, scale : Double) -> UInt64 {
  let scaled = x * scale
  let clamped = if scaled > 1.0e15 {
    1.0e15
  } else if scaled < -1.0e15 {
    -1.0e15
  } else {
    scaled
  }
  clamped.round().to_int64().reinterpret_as_uint64()
}

fn fold_stats(h_in : UInt64, s : SimStats) -> UInt64 {
  if s.rotations <= 0 || s.reinsertions <= 0 || s.overlap_pairs <= 0 {
    abort("dynamic BVH scenario did not exercise rotations/reinsertions")
  }
  if s.total_surface_area.is_nan() || s.energy_sum.is_nan() || s.pos_sum.is_nan() {
    abort("dynamic BVH simulation produced NaN")
  }
  let mut h = hash_mix(h_in, s.scenario_id.to_uint64())
  h = hash_mix(h, s.tree_height.to_uint64())
  h = hash_mix(h, s.node_count.to_uint64())
  h = hash_mix(h, s.rotations.to_uint64())
  h = hash_mix(h, s.reinsertions.to_uint64())
  h = hash_mix(h, s.overlap_pairs.to_uint64())
  h = hash_mix(h, s.ray_hits.to_uint64())
  h = hash_mix(h, quantize_f64(s.total_surface_area, 100.0))
  h = hash_mix(h, quantize_f64(s.energy_sum, 1000.0))
  h = hash_mix(h, quantize_f64(s.pos_sum, 10000.0))
  h
}

pub fn benchmark() -> UInt64 {
  let mut h : UInt64 = 0xcbf29ce484222325UL
  h = fold_stats(h, run_broadphase_scenario(1, 180, 65, 0.25, 2.0, 0x13579BDF2468ACE0UL))
  h = fold_stats(h, run_broadphase_scenario(2, 240, 55, 0.15, 2.5, 0xCAFEBABE87654321UL))
  h
}
