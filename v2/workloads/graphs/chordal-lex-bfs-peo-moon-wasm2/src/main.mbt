// ============================================================================
// Benchmark Entrypoint: Lex-BFS Chordal Recognition, PEO & Optimal Coloring
// ============================================================================

pub fn benchmark() -> UInt64 {
  let corpus = build_corpus()
  let mut h = 14695981039346656037UL

  for gi = 0; gi < corpus.length(); gi = gi + 1 {
    let g = corpus[gi]
    let comps = count_components(g)
    let lex = lex_bfs(g)
    let audit = verify_peo_and_color(g, lex)

    if audit.is_chordal != g.expect_chordal {
      abort("chordal recognition classification mismatch")
    }
    if !audit.is_chordal && audit.witness_v == -1 {
      abort("non-chordal graph missing PEO violation witness")
    }

    h = fnv_mix_int(h, g.n)
    h = fnv_mix_int(h, g.edge_count)
    h = fnv_mix_int(h, comps)
    h = fnv_mix_int(h, if audit.is_chordal { 1 } else { 0 })
    h = fnv_mix_int(h, audit.chromatic_number)
    h = fnv_mix_int(h, audit.omega)
    h = fnv_mix_int(h, lex.refinements)
    h = fnv_mix_int(h, audit.follower_checks)
    h = fnv_mix_int(h, audit.witness_v)
    h = fnv_mix_int(h, audit.witness_w)
    h = fnv_mix_int(h, audit.witness_u)

    for i = 0; i < g.n; i = i + 1 {
      h = fnv_mix_int(h, lex.peo[i])
      h = fnv_mix_int(h, audit.colors[i])
    }
    for i = 0; i < audit.max_clique.length(); i = i + 1 {
      h = fnv_mix_int(h, audit.max_clique[i])
    }
  }

  h
}
