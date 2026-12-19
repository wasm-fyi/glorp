///|
fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 29)
}

///|
fn hash_f64(h : UInt64, x : Double) -> UInt64 {
  let scaled = x * 1000000.0
  let clamped = if scaled > 1.0e15 {
    1.0e15
  } else if scaled < -1.0e15 {
    -1.0e15
  } else {
    scaled
  }
  fnv_mix(h, clamped.round().to_int64().reinterpret_as_uint64())
}

///|
pub fn benchmark() -> UInt64 {
  let mut h : UInt64 = 0xcbf29ce484222325UL

  // Case 1: Flapping bird wing (combined plunge + pitch + dihedral flapping)
  let bird_cfg : WingConfig = {
    nc: 4,
    ns: 8,
    chord: 1.0,
    span: 4.5,
    u_inf: 8.0,
    pitch_amp: 0.24,
    plunge_amp: 0.35,
    flap_amp: 0.22,
    reduced_freq: 0.35,
    camber: 0.04,
    is_rotor: false,
  }
  let (m1, g1, w1) = run_uvlm_simulation(bird_cfg, 14, 0.035)
  h = hash_f64(h, m1.cl_mean)
  h = hash_f64(h, m1.cd_mean)
  h = hash_f64(h, m1.cl_peak)
  h = hash_f64(h, m1.wake_height)
  h = hash_f64(h, m1.total_circ)
  for i = 0; i < g1.length(); i = i + 4 {
    h = hash_f64(h, g1[i])
  }
  for r = 0; r < w1.length(); r = r + 1 {
    let row = w1[r]
    for k = 0; k < row.nodes.length(); k = k + 2 {
      h = hash_f64(h, row.nodes[k].x)
      h = hash_f64(h, row.nodes[k].z)
    }
  }

  // Case 2: Rotating wind turbine blade with cyclic pitch
  let turbine_cfg : WingConfig = {
    nc: 4,
    ns: 8,
    chord: 0.85,
    span: 5.0,
    u_inf: 6.5,
    pitch_amp: 0.14,
    plunge_amp: 0.0,
    flap_amp: 0.05,
    reduced_freq: 0.45,
    camber: 0.03,
    is_rotor: true,
  }
  let (m2, g2, w2) = run_uvlm_simulation(turbine_cfg, 12, 0.03)
  h = hash_f64(h, m2.cl_mean)
  h = hash_f64(h, m2.cd_mean)
  h = hash_f64(h, m2.cl_peak)
  h = hash_f64(h, m2.wake_height)
  h = hash_f64(h, m2.total_circ)
  for i = 0; i < g2.length(); i = i + 4 {
    h = hash_f64(h, g2[i])
  }
  for r = 0; r < w2.length(); r = r + 1 {
    let row = w2[r]
    for k = 0; k < row.nodes.length(); k = k + 2 {
      h = hash_f64(h, row.nodes[k].y)
      h = hash_f64(h, row.nodes[k].z)
    }
  }

  let _ = @buffer.new()
  h
}
