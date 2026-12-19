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

fn fold_tear_result(h_in : UInt64, r : TearResult) -> UInt64 {
  if r.cohesive_inserted <= 0 || r.fully_torn <= 0 {
    abort("cohesive zone engine did not nucleate and propagate tear")
  }
  if r.elastic_energy.is_nan() || r.kinetic_energy.is_nan() || r.pos_checksum.is_nan() {
    abort("cohesive zone simulation produced NaN")
  }

  let mut h = hash_mix(h_in, r.id.to_uint64())
  h = hash_mix(h, r.cohesive_inserted.to_uint64())
  h = hash_mix(h, r.fully_torn.to_uint64())
  h = hash_mix(h, r.final_vertices.to_uint64())
  h = hash_mix(h, r.components.to_uint64())
  h = hash_mix(h, quantize_f64(r.mean_damage, 100000.0))
  h = hash_mix(h, quantize_f64(r.elastic_energy, 1000.0))
  h = hash_mix(h, quantize_f64(r.kinetic_energy, 1000.0))
  h = hash_mix(h, quantize_f64(r.pos_checksum, 10000.0))
  h
}

pub fn benchmark() -> UInt64 {
  let mut h : UInt64 = 0xcbf29ce484222325UL
  h = fold_tear_result(h, run_mode1_notched_rip())
  h = fold_tear_result(h, run_cross_shear_membrane())
  h = fold_tear_result(h, run_impactor_drape_tear())
  h
}
