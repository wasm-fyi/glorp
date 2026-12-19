// ============================================================================
// Benchmark Entrypoint: Weighted CYK & Probabilistic Earley CFG Parser
// ============================================================================

fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 31)
}

fn qprob(p : Double) -> UInt64 {
  if p <= 0.0 {
    return 0UL
  }
  // Quantize scaled mantissa & exponent deterministically using ln/floor
  let lg = @math.ln(p)
  let scaled = (lg * 1000000.0).round().to_int64().reinterpret_as_uint64()
  scaled
}

pub fn benchmark() -> UInt64 {
  let corpus = build_grammar_corpus()
  let mut h : UInt64 = 14695981039346656037UL

  for g_idx = 0; g_idx < corpus.length(); g_idx = g_idx + 1 {
    let (grammar, sentences) = corpus[g_idx]
    let cnf = grammar.to_cnf()
    h = fnv_mix(h, g_idx.to_uint64())
    h = fnv_mix(h, cnf.num_nt.to_uint64())
    h = fnv_mix(h, cnf.binary_rules.length().to_uint64())

    for s_idx = 0; s_idx < sentences.length(); s_idx = s_idx + 1 {
      let sent = sentences[s_idx]
      let e_res = parse_earley(grammar, sent)
      let c_res = parse_cyk(cnf, sent)

      if !e_res.recognized || !c_res.recognized {
        abort("sentence failed to parse")
      }

      // Cross-check inside and Viterbi probabilities between Earley and CYK
      let rel_in = (e_res.total_inside - c_res.total_inside).abs() /
        (if c_res.total_inside > 0.0 { c_res.total_inside } else { 1.0 })
      let rel_vit = (e_res.viterbi_prob - c_res.viterbi_prob).abs() /
        (if c_res.viterbi_prob > 0.0 { c_res.viterbi_prob } else { 1.0 })
      if rel_in > 1.0e-9 || rel_vit > 1.0e-9 {
        abort("earley/cyk probability mismatch")
      }

      h = fnv_mix(h, s_idx.to_uint64())
      h = fnv_mix(h, e_res.total_items.to_uint64())
      h = fnv_mix(h, c_res.active_cells.to_uint64())
      h = fnv_mix(h, qprob(e_res.total_inside))
      h = fnv_mix(h, qprob(e_res.viterbi_prob))
      h = fnv_mix(h, qprob(c_res.total_inside))

      for pi = 0; pi < e_res.prefix_probs.length(); pi = pi + 1 {
        h = fnv_mix(h, qprob(e_res.prefix_probs[pi]))
      }

      match e_res.best_tree {
        Some(tree) => {
          h = fnv_mix(h, tree.node_count().to_uint64())
          h = tree.hash_tree(h)
        }
        None => abort("missing viterbi parse tree")
      }
    }
  }
  h
}
