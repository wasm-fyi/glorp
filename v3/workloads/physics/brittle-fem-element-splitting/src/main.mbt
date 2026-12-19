// ============================================================================
// Brittle FEM Element Splitting Engine - Benchmark Entrypoint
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

fn fold_result(h_in : UInt64, r : ScenarioResult) -> UInt64 {
  // Verify genuine fracture occurred and simulation stayed finite & physical
  if r.nodes_split <= 0 || r.tets_subdivided <= 0 || r.crack_area <= 0.0 {
    abort("brittle fracture scenario did not nucleate cracks")
  }
  if r.final_elastic.is_nan() || r.final_kinetic.is_nan() || r.pos_checksum.is_nan() {
    abort("brittle fracture simulation produced NaN")
  }

  let mut h = hash_mix(h_in, r.id.to_uint64())
  h = hash_mix(h, r.nodes_split.to_uint64())
  h = hash_mix(h, r.tets_subdivided.to_uint64())
  h = hash_mix(h, r.edges_cut.to_uint64())
  h = hash_mix(h, r.active_tets.to_uint64())
  h = hash_mix(h, r.total_nodes.to_uint64())
  h = hash_mix(h, r.fragments.fragment_count.to_uint64())
  h = hash_mix(h, r.fragments.largest_frag_tets.to_uint64())
  h = hash_mix(h, r.fragments.smallest_frag_tets.to_uint64())
  h = hash_mix(h, quantize_f64(r.crack_area, 100000.0))
  h = hash_mix(h, quantize_f64(r.peak_stress, 10.0))
  h = hash_mix(h, quantize_f64(r.final_elastic, 1000.0))
  h = hash_mix(h, quantize_f64(r.final_kinetic, 1000.0))
  h = hash_mix(h, quantize_f64(r.fragments.total_active_vol, 100000.0))
  h = hash_mix(h, quantize_f64(r.pos_checksum, 10000.0))
  h
}

pub fn benchmark() -> UInt64 {
  let mut h : UInt64 = 0xcbf29ce484222325UL
  h = fold_result(h, run_notched_tensile_bar())
  h = fold_result(h, run_impact_glass_plate())
  h = fold_result(h, run_bending_torsion_beam())
  h
}
