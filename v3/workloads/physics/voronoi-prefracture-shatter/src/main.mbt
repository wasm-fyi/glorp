// ============================================================================
// Voronoi Pre-Fracture & Shatter Stress-Graph - Benchmark Entrypoint
// Pure, idempotent, zero imports, Wasm 3.0 GC + typed-func-refs + exceptions.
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

fn fold_result(h_in : UInt64, r : ShatterScenarioResult) -> UInt64 {
  if r.shard_count < 10 || r.broken_bonds <= 0 || r.detached_clusters <= 0 {
    abort("prefracture scenario failed to break bonds and detach clusters")
  }
  if r.debris_ke.is_nan() || r.disp_checksum.is_nan() {
    abort("prefracture scenario produced NaN")
  }

  let mut h = hash_mix(h_in, r.id.to_uint64())
  h = hash_mix(h, r.shard_count.to_uint64())
  h = hash_mix(h, r.bond_count.to_uint64())
  h = hash_mix(h, r.broken_bonds.to_uint64())
  h = hash_mix(h, r.detached_clusters.to_uint64())
  h = hash_mix(h, r.exceptions_handled.to_uint64())
  h = hash_mix(h, quantize_f64(r.falling_mass, 100.0))
  h = hash_mix(h, quantize_f64(r.anchored_mass, 100.0))
  h = hash_mix(h, quantize_f64(r.debris_ke, 100.0))
  h = hash_mix(h, quantize_f64(r.disp_checksum, 1000.0))
  h
}

pub fn benchmark() -> UInt64 {
  let mut h : UInt64 = 0xcbf29ce484222325UL
  h = fold_result(h, run_wall_shatter())
  h = fold_result(h, run_pillar_shatter())
  h = fold_result(h, run_dual_blast_barrier())
  h
}
