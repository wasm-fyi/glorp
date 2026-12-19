///|
fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
pub fn benchmark() -> UInt64 {
  let configs : FixedArray[SimConfig] = [
    {
      n_samples: 36,
      genome_len: 100000,
      ne_base: 10000.0,
      recomb_rate: 1.5e-8,
      mut_rate: 2.2e-8,
      seed: 0x1122334455667788UL,
    },
    {
      n_samples: 32,
      genome_len: 120000,
      ne_base: 12000.0,
      recomb_rate: 2.0e-8,
      mut_rate: 2.0e-8,
      seed: 0x9E3779B97F4A7C15UL,
    },
    {
      n_samples: 40,
      genome_len: 90000,
      ne_base: 8000.0,
      recomb_rate: 1.8e-8,
      mut_rate: 2.5e-8,
      seed: 0xD1B54A32D192ED03UL,
    },
  ]

  // Typed demographic size callbacks (WasmGC typed function references)
  let demog_funcs : FixedArray[(Double, Double) -> Double] = [
    fn(ne : Double, _t : Double) -> Double { ne }, // Constant Ne
    fn(ne : Double, t : Double) -> Double {
      // Exponential expansion backwards in time -> smaller Ne in deep past
      if t < 8000.0 {
        ne * @math.exp(-0.00012 * t)
      } else {
        ne * 0.38
      }
    },
    fn(ne : Double, t : Double) -> Double {
      // Ancient bottleneck between t=2000 and t=6000 generations
      if t >= 2000.0 && t <= 6000.0 {
        ne * 0.35
      } else {
        ne
      }
    },
  ]

  let mut digest = 14695981039346656037UL

  for c = 0; c < configs.length(); c = c + 1 {
    let ts = run_hudson_simulation(configs[c], demog_funcs[c])
    let (tree_count, mean_tmrca, pi, theta_w) = ts.compute_popgen_stats()

    digest = mix64(digest, ts.node_times.length().to_uint64())
    digest = mix64(digest, ts.edges.length().to_uint64())
    digest = mix64(digest, ts.sites.length().to_uint64())
    digest = mix64(digest, ts.mutations.length().to_uint64())
    digest = mix64(digest, tree_count.to_uint64())
    digest = mix64(digest, (mean_tmrca * 100.0).to_int64().reinterpret_as_uint64())
    digest = mix64(digest, (pi * 1.0e8).to_int64().reinterpret_as_uint64())
    digest = mix64(digest, (theta_w * 1.0e8).to_int64().reinterpret_as_uint64())

    let edge_step = if ts.edges.length() > 64 { ts.edges.length() / 64 } else { 1 }
    for e = 0; e < ts.edges.length(); e = e + edge_step {
      let edge = ts.edges[e]
      digest = mix64(digest, edge.left.to_uint64())
      digest = mix64(digest, edge.right.to_uint64())
      digest = mix64(digest, edge.parent.to_uint64())
      digest = mix64(digest, edge.child.to_uint64())
    }
  }

  digest
}
