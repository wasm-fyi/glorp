// ============================================================================
// Featherstone O(n) Articulated Body Algorithm - Benchmark Entrypoint
// Pure, idempotent, zero imports, Wasm 3.0 GC + typed function refs + tail-call.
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

fn run_chain_sim(
  tree : KinematicTree,
  steps : Int,
  dt : Double,
  drive_amp : Double,
  scenario_id : Int,
) -> UInt64 {
  let mut t = 0.0
  for step = 0; step < steps; step = step + 1 {
    rk4_step(tree, t, dt, drive_amp)
    t = t + dt
  }
  forward_dynamics_aba(tree, t, drive_amp)
  let (ke, ang_mom) = compute_tree_energy_and_momentum(tree)
  if ke.is_nan() || ang_mom.is_nan() || ke <= 0.0 {
    abort("Featherstone ABA simulation produced invalid kinetic energy")
  }
  let mut h = hash_mix(0xcbf29ce484222325UL, scenario_id.to_uint64())
  h = hash_mix(h, tree.links.length().to_uint64())
  h = hash_mix(h, quantize_f64(ke, 10000.0))
  h = hash_mix(h, quantize_f64(ang_mom, 10000.0))
  for i = 0; i < tree.links.length(); i = i + 1 {
    let l = tree.links[i]
    if l.q.is_nan() || l.qd.is_nan() || l.qdd.is_nan() {
      abort("Featherstone ABA link state became NaN")
    }
    h = hash_mix(h, quantize_f64(l.q, 100000.0))
    h = hash_mix(h, quantize_f64(l.qd, 10000.0))
  }
  h
}

pub fn benchmark() -> UInt64 {
  let chain100 = build_100_link_manipulator()
  let h1 = run_chain_sim(chain100, 12, 0.004, 0.14, 1)

  let ragdoll = build_branching_ragdoll()
  let h2 = run_chain_sim(ragdoll, 18, 0.004, 0.08, 2)

  hash_mix(h1, h2)
}
