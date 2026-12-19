///|
fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
fn hash_string(h : UInt64, s : String) -> UInt64 {
  let mut acc = h
  for ch in s {
    acc = mix64(acc, ch.to_int().to_uint64())
  }
  acc
}

///|
/// Run multi-locus ASTRAL quartet-score species-tree solver across two ILS regimes
/// and return (digest, total_quartets_scored, total_rf) via multivalue internals.
fn run_astral_experiment(
  seed : UInt64,
  n_loci : Int,
  with_dropout : Bool,
) -> (UInt64, Int64, Int) {
  let ref_model = build_reference_species_tree()
  let rng = SplitMix::new(seed)

  let newicks : Array[String] = []
  for _g = 0; _g < n_loci; _g = _g + 1 {
    newicks.push(simulate_ils_gene_tree_newick(ref_model, rng, with_dropout))
  }

  let parsed : Array[ParsedTree] = []
  for g = 0; g < newicks.length(); g = g + 1 {
    parsed.push(parse_newick(newicks[g]))
  }

  let space = build_candidate_clade_space(parsed)
  let gene_indices = index_gene_trees(parsed)
  let sol = solve_astral_dp(space, gene_indices, ref_model)
  let out_newick = serialize_newick(sol.species_tree)

  let mut h = 14695981039346656037UL
  h = mix64(h, sol.optimal_quartet_score.reinterpret_as_uint64())
  h = mix64(h, sol.total_gene_quartets.reinterpret_as_uint64())
  h = mix64(h, sol.rf_distance.to_uint64())
  h = mix64(h, sol.cache_hits.to_uint64())
  h = mix64(h, sol.cache_misses.to_uint64())
  h = mix64(h, sol.candidate_clades.to_uint64())
  h = hash_string(h, out_newick)

  (h, sol.optimal_quartet_score, sol.rf_distance)
}

///|
pub fn benchmark() -> UInt64 {
  let (h1, q1, rf1) = run_astral_experiment(0xA574A12026001UL, 140, false)
  let (h2, q2, rf2) = run_astral_experiment(0xA574A12026002UL, 140, true)

  let mut digest = 14695981039346656037UL
  digest = mix64(digest, h1)
  digest = mix64(digest, q1.reinterpret_as_uint64())
  digest = mix64(digest, rf1.to_uint64())
  digest = mix64(digest, h2)
  digest = mix64(digest, q2.reinterpret_as_uint64())
  digest = mix64(digest, rf2.to_uint64())
  digest
}
