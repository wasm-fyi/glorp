// ============================================================================
// Dynamic Voronoi Fracture Engine - Benchmark Entrypoint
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

fn fold_stats(h_in : UInt64, s : ScenarioStats) -> UInt64 {
  if s.shatter_events <= 0 || s.total_shards < 4 {
    abort("voronoi fracture scenario did not shatter")
  }
  if s.kinetic_energy.is_nan() || s.pos_digest.is_nan() || s.mass_err.is_nan() {
    abort("voronoi fracture produced NaN")
  }

  let mut h = hash_mix(h_in, s.id.to_uint64())
  h = hash_mix(h, s.alive_bodies.to_uint64())
  h = hash_mix(h, s.shatter_events.to_uint64())
  h = hash_mix(h, s.total_shards.to_uint64())
  h = hash_mix(h, s.islands_built.to_uint64())
  h = hash_mix(h, quantize_f64(s.mass_err, 10000.0))
  h = hash_mix(h, quantize_f64(s.momentum_err, 100.0))
  h = hash_mix(h, quantize_f64(s.kinetic_energy, 10.0))
  h = hash_mix(h, quantize_f64(s.pos_digest, 1000.0))
  h
}

pub fn benchmark() -> UInt64 {
  let mut h : UInt64 = 0xcbf29ce484222325UL
  h = fold_stats(h, run_beam_impact_scenario())
  h = fold_stats(h, run_pillar_cascade_scenario())
  h = fold_stats(h, run_spinning_rotor_scenario())
  h
}
