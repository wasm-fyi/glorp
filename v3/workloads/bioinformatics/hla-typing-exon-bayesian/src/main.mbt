// ============================================================================
// IMGT/HLA Multi-Exon Bayesian Allele Caller Entrypoint
// ============================================================================

fn hash_trie_node(nd : ExonTrieNode, depth : Int) -> UInt64 {
  let mut h = (depth.to_uint64() << 32) | nd.edge.length().to_uint64()
  for i = 0; i < nd.allele_ids.length(); i = i + 1 {
    h = mix64(h, nd.allele_ids[i].to_uint64() + 1UL)
  }
  for i = 0; i < nd.edge.length() && i < 8; i = i + 1 {
    h = mix64(h, nd.edge[i].to_uint64())
  }
  h
}

/// Typed-function-reference fold over called HLA alleles and their EM weights
fn fold_called_alleles(
  panel : HlaLocusPanel,
  theta : Array[Double],
  scorer : (HlaAllele, Double) -> UInt64,
) -> UInt64 {
  let mut acc = 0x517CC1B727220A95UL
  for i = 0; i < panel.alleles.length(); i = i + 1 {
    if theta[i] > 0.005 {
      acc = mix64(acc, scorer(panel.alleles[i], theta[i]))
    }
  }
  acc
}

fn score_allele_weight(al : HlaAllele, w : Double) -> UInt64 {
  // Use saturating float-to-int conversion (nontrapping-fptoint)
  let scaled = (w * 1_000_000.0).to_int()
  let code = (al.locus << 24) |
    (al.field1 << 16) |
    (al.field2 << 8) |
    (al.field3 << 4) |
    al.field4
  mix64(code.to_uint64(), scaled.to_uint64())
}

pub fn benchmark() -> UInt64 {
  let rng : Ref[UInt64] = { val: 0x41A0_2026_E304_BA99UL }
  let panels = build_imgt_panels(rng)
  let reads = sample_paired_reads(panels, 120, rng)
  let (log_match, log_mis) = build_phred_tables()

  let mut hash = 0xCBF29CE484222325UL
  let mut exact_2field_hits = 0
  let mut total_trie_nodes = 0

  for loc = 0; loc < panels.length(); loc = loc + 1 {
    let panel = panels[loc]
    let bundle = build_locus_trie_bundle(panel)
    for e = 0; e < 3; e = e + 1 {
      let tr = bundle.tries[e]
      total_trie_nodes = total_trie_nodes + tr.node_count
      let th = walk_exon_trie(tr.root, 0, hash_trie_node)
      hash = mix64(hash, th)
      hash = mix64(hash, tr.compressed_edges.to_uint64())
    }

    let rows = align_locus_reads(panel, bundle, reads, log_match, log_mis)
    let call = run_em_and_diploid_call(panel, rows)

    // Verify 2-field HLA typing accuracy against planted diploid truth
    let tu = if panel.truth_u <= panel.truth_v {
      panel.truth_u
    } else {
      panel.truth_v
    }
    let tv = if panel.truth_u <= panel.truth_v {
      panel.truth_v
    } else {
      panel.truth_u
    }
    let cu = panel.alleles[call.allele_u]
    let cv = panel.alleles[call.allele_v]
    let exp_u = panel.alleles[tu]
    let exp_v = panel.alleles[tv]
    if cu.field1 == exp_u.field1 &&
       cu.field2 == exp_u.field2 &&
       cv.field1 == exp_v.field1 &&
       cv.field2 == exp_v.field2 {
      exact_2field_hits = exact_2field_hits + 1
    }

    // Saturating fptoint conversions for posterior & log-likelihood folding
    let post_ppm = (call.posterior_prob * 1_000_000.0).to_int()
    let ll_scaled = (call.em_log_likelihood * 100.0).to_int()
    let allele_digest = fold_called_alleles(
      panel,
      call.top_allele_theta,
      score_allele_weight,
    )

    hash = mix64(hash, (call.locus_id << 16 | call.allele_u << 8 | call.allele_v).to_uint64())
    hash = mix64(hash, post_ppm.to_uint64())
    hash = mix64(hash, ll_scaled.to_uint64())
    hash = mix64(hash, call.em_iters.to_uint64())
    hash = mix64(hash, call.g_group_ambiguities.to_uint64())
    hash = mix64(hash, allele_digest)
  }

  if exact_2field_hits < 4 {
    abort("HLA diploid calling accuracy below threshold")
  }

  hash = mix64(hash, exact_2field_hits.to_uint64())
  mix64(hash, total_trie_nodes.to_uint64())
}
