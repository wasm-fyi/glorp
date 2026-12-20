///|
fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
pub fn benchmark() -> UInt64 {
  let rng = Rng::new(0x4345_4E54_524F_4944UL)
  let mut h = 14695981039346656037UL

  let sizes = [2048, 3072, 2560]
  for s_idx = 0; s_idx < sizes.length(); s_idx = s_idx + 1 {
    let n = sizes[s_idx]
    let tree = Tree::build(n, s_idx, rng)
    let decomp = CentroidDecomp::build(tree)
    let oracle = DistanceOracle::new(decomp)

    h = fnv_mix(h, decomp.root_centroid.to_uint64())
    h = fnv_mix(h, decomp.max_level.to_uint64())
    for k = 0; k < decomp.path_hist_counts.length(); k = k + 1 {
      h = fnv_mix(h, decomp.path_hist_counts[k].reinterpret_as_uint64())
    }

    // Seed initial marked nodes
    oracle.mark(0)
    oracle.mark(n / 2)

    // Interleave 900 dynamic mark + closest-marked-node + LCA distance cross-checks
    for q = 0; q < 900; q = q + 1 {
      if (q & 3) == 0 {
        let u = rng.next_int(n)
        oracle.mark(u)
      }
      let v = rng.next_int(n)
      let closest = oracle.query_closest(v)
      let total_d = oracle.query_total_dist(v)
      let lca_sample = tree.dist_weighted(v, (v * 7 + q) % n)
      h = fnv_mix(h, closest.to_uint64())
      h = fnv_mix(h, total_d.reinterpret_as_uint64())
      h = fnv_mix(h, lca_sample.to_uint64())
      h = fnv_mix(h, oracle.marked_count[decomp.root_centroid].to_uint64())
    }
  }

  h
}
