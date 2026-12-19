///|
fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
fn hash_tree(node : VesselNode, h_in : UInt64) -> UInt64 {
  let mut h = fnv_mix(h_in, node.id.to_uint64())
  let n = node.n_cells
  for i = 0; i < n; i = i + 1 {
    let p = tube_pressure(node.area[i], node.a0, node.beta)
    let q = node.flow[i]
    let abs_s = node.wss_abs_sum[i]
    let sig_s = node.wss_signed_sum[i]
    let abs_sig = if sig_s < 0.0 { -sig_s } else { sig_s }
    let osi = if abs_s > 1.0e-12 { 0.5 * (1.0 - abs_sig / abs_s) } else { 0.0 }
    h = fnv_mix(h, (p * 100.0).to_int64().reinterpret_as_uint64())
    h = fnv_mix(h, (q * 1.0e7).to_int64().reinterpret_as_uint64())
    h = fnv_mix(h, (osi * 1.0e6).to_int64().reinterpret_as_uint64())
  }
  match node.boundary {
    Bifurcation(d1, d2) => {
      let h1 = hash_tree(d1, h)
      hash_tree(d2, h1)
    }
    Windkessel(wk) => {
      let h1 = fnv_mix(h, (wk.p_cap * 100.0).to_int64().reinterpret_as_uint64())
      fnv_mix(h1, (wk.q_last * 1.0e7).to_int64().reinterpret_as_uint64())
    }
  }
}

///|
/// Tail-recursive cardiac-cycle simulation loop across the GC arterial tree.
fn run_cardiac_steps(
  root : VesselNode,
  step : Int,
  total_steps : Int,
  dt : Double,
  period : Double,
  rheology_fn : (Double, Double) -> Double,
  hematocrit : Double,
) -> Unit {
  if step >= total_steps {
    return
  }
  let t = step.to_double() * dt
  let q_in = aortic_inflow_waveform(t, period)
  apply_aortic_inflow(root, q_in)
  step_tree(root, dt, rheology_fn, hematocrit)
  run_cardiac_steps(root, step + 1, total_steps, dt, period, rheology_fn, hematocrit)
}

///|
pub fn benchmark() -> UInt64 {
  let models : Array[(Double, Double) -> Double] = [
    fn(g, h) { casson_wall_shear(g, h) },
    fn(g, h) { carreau_wall_shear(g, h) },
  ]
  let hematocrits = [0.45, 0.54]
  let dt = 0.0008
  let period = 0.72
  let total_steps = 360

  let mut h = 14695981039346656037UL
  for m = 0; m < 2; m = m + 1 {
    let root = build_arterial_tree()
    run_cardiac_steps(root, 0, total_steps, dt, period, models[m], hematocrits[m])
    h = hash_tree(root, h)
  }
  h
}
