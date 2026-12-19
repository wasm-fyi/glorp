// ============================================================================
// Benchmark Entrypoint: Lengauer-Tarjan Dominator, Post-Dom & SSA IDF
// ============================================================================

pub fn benchmark() -> UInt64 {
  let corpus = build_cfg_corpus()
  let mut h = 14695981039346656037UL

  for ci = 0; ci < corpus.length(); ci = ci + 1 {
    let cfg = corpus[ci]
    let dom = compute_lengauer_tarjan(cfg)
    let fi = compute_dominance_frontiers(cfg, dom)
    audit_dominators_and_frontiers(cfg, dom, fi)

    // Compute Iterated Dominance Frontier (SSA phi placement) for deterministic def blocks
    let defs : Array[Int] = []
    for v = 0; v < cfg.n; v = v + 1 {
      if v % 7 == 1 && dom.semi_num[v] >= 0 {
        defs.push(v)
      }
    }
    let idf = compute_iterated_df(cfg.n, dom, fi, defs)

    // Post-Dominator Tree & Reverse Dominance Frontiers (Control Dependence)
    let rcfg = cfg.build_reverse_for_postdom()
    let pdom = compute_lengauer_tarjan(rcfg)
    let rfi = compute_dominance_frontiers(rcfg, pdom)
    audit_dominators_and_frontiers(rcfg, pdom, rfi)

    h = fnv_mix_int(h, cfg.n)
    h = fnv_mix_int(h, cfg.edge_count)
    h = fnv_mix_int(h, dom.reachable_count)
    h = fnv_mix_int(h, dom.dsu_compressions)
    h = fnv_mix_int(h, fi.total_df_size)
    h = fnv_mix_int(h, idf.length())
    h = fnv_mix_int(h, pdom.reachable_count)
    h = fnv_mix_int(h, rfi.total_df_size)

    for v = 0; v < cfg.n; v = v + 1 {
      h = fnv_mix_int(h, dom.idom[v])
      h = fnv_mix_int(h, dom.sdom[v])
      h = fnv_mix_int(h, dom.depth[v])
      h = fnv_mix_int(h, fi.df[v].length())
      h = fnv_mix_int(h, pdom.idom[v])
    }
    for i = 0; i < idf.length(); i = i + 1 {
      h = fnv_mix_int(h, idf[i])
    }
  }

  h
}
