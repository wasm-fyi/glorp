fn hash_mix(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 29)
}

fn quantize_f64(x : Double, scale : Double) -> UInt64 {
  let scaled = x * scale
  let clamped = if scaled > 1.0e14 {
    1.0e14
  } else if scaled < -1.0e14 {
    -1.0e14
  } else {
    scaled
  }
  clamped.round().to_int64().reinterpret_as_uint64()
}

fn fold_summary(h_in : UInt64, s : SimSummary) -> UInt64 {
  if s.kinetic <= 0.0 || s.kinetic.is_nan() || s.potential.is_nan() || s.pos_checksum.is_nan() {
    abort("non-physical N-body simulation state")
  }
  if s.monopole_evals <= 0 || s.direct_evals <= 0 {
    abort("octree traversal did not perform Barnes-Hut multipole pruning")
  }

  let mut h = hash_mix(h_in, s.id.to_uint64())
  h = hash_mix(h, s.body_count.to_uint64())
  h = hash_mix(h, s.monopole_evals.to_uint64())
  h = hash_mix(h, s.direct_evals.to_uint64())
  h = hash_mix(h, quantize_f64(s.kinetic, 10000.0))
  h = hash_mix(h, quantize_f64(s.potential, 10000.0))
  h = hash_mix(h, quantize_f64(s.momentum_norm, 100000.0))
  h = hash_mix(h, quantize_f64(s.ang_momentum_norm, 10000.0))
  h = hash_mix(h, quantize_f64(s.half_mass_radius, 10000.0))
  h = hash_mix(h, quantize_f64(s.pos_checksum, 10000.0))
  h
}

pub fn benchmark() -> UInt64 {
  let mut h : UInt64 = 0xcbf29ce484222325UL
  h = fold_summary(h, run_colliding_galaxies())
  h = fold_summary(h, run_plummer_cluster())
  h = fold_summary(h, run_triple_binary_ring())
  h
}
