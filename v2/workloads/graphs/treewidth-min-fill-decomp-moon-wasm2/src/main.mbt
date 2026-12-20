// ============================================================================
// Exported Benchmark Entrypoint: Min-Fill Treewidth + Nice Tree DP
// ============================================================================

fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn fnv_mix_int(h : UInt64, v : Int) -> UInt64 {
  fnv_mix(h, v.to_uint64())
}

pub fn benchmark() -> UInt64 {
  let corpus = build_corpus()
  let mut hash = 14695981039346656037UL

  for gi = 0; gi < corpus.length(); gi = gi + 1 {
    let g = corpus[gi]
    let et = compute_min_fill_tree(g)
    let nt = build_nice_tree(et)
    verify_nice_tree(g, nt)

    let mwis_dp = solve_mwis_nice_tree(g, nt)
    if g.n <= 20 {
      let mwis_ref = solve_mwis_exact_bnb(g)
      if mwis_dp != mwis_ref {
        abort("MWIS DP mismatch vs branch-and-bound oracle")
      }
    }

    hash = fnv_mix_int(hash, g.n)
    hash = fnv_mix_int(hash, g.edge_count())
    hash = fnv_mix_int(hash, et.treewidth)
    hash = fnv_mix_int(hash, et.fill_edges)
    hash = fnv_mix_int(hash, nt.nodes.length())
    hash = fnv_mix_int(hash, nt.leaf_count)
    hash = fnv_mix_int(hash, nt.intro_count)
    hash = fnv_mix_int(hash, nt.forget_count)
    hash = fnv_mix_int(hash, nt.join_count)
    hash = fnv_mix_int(hash, mwis_dp)
    for i = 0; i < et.order.length(); i = i + 1 {
      hash = fnv_mix_int(hash, et.order[i])
    }
  }

  hash
}
