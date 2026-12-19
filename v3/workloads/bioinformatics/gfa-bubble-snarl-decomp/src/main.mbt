// ============================================================================
// Pangenome GFA Snarl / Ultrabubble Cactus Solver Entrypoint
// ============================================================================

fn score_snarl_site(site : SnarlSite, depth : Int) -> UInt64 {
  let mut h = (site.id.to_uint64() << 32) | (depth.to_uint64() << 24)
  h = h ^ (snarl_kind_code(site.kind).to_uint64() << 20)
  h = h ^ (site.start_side.to_uint64() << 10) ^ site.end_side.to_uint64()
  h = mix64(h, site.allele_count.to_uint64())
  h = mix64(h, (site.min_bp.to_uint64() << 16) | site.max_bp.to_uint64())
  if site.has_inversion {
    h = mix64(h, 0xCAFE_BEEFUL)
  }
  for i = 0; i < site.interior_segs.length(); i = i + 1 {
    h = mix64(h, site.interior_segs[i].to_uint64())
  }
  h
}

fn score_bridge_node(node : BridgeTreeNode, depth : Int) -> UInt64 {
  let mut h = mix64(node.id.to_uint64(), depth.to_uint64())
  h = mix64(h, node.nets.length().to_uint64())
  h = mix64(h, node.cycle_edges.length().to_uint64())
  for i = 0; i < node.euler_walks.length(); i = i + 1 {
    let w = node.euler_walks[i]
    h = mix64(h, w.length().to_uint64())
    for j = 0; j < w.length(); j = j + 1 {
      h = mix64(h, w[j].to_uint64())
    }
  }
  h
}

pub fn benchmark() -> UInt64 {
  let rng : Ref[UInt64] = { val: 0x6FA0_CACC_7055_2026UL }
  let mut total_hash = 0xCBF29CE484222325UL

  let mut sum_ultrabubbles = 0
  let mut sum_cyclic = 0
  let mut sum_tipped = 0
  let mut sum_bridges = 0

  for locus = 0; locus < 4; locus = locus + 1 {
    let gfa_bytes = generate_pangenome_gfa(locus, rng)
    let graph = parse_gfa_graph(gfa_bytes)
    let cactus = build_cactus_graph(graph)
    let decomp = decompose_snarls(graph, cactus)

    sum_ultrabubbles = sum_ultrabubbles + decomp.ultrabubble_count
    sum_cyclic = sum_cyclic + decomp.cyclic_count
    sum_tipped = sum_tipped + decomp.tipped_count
    sum_bridges = sum_bridges + cactus.total_bridges

    // Typed function-reference traversals over WasmGC trees
    let bt_hash = visit_bridge_tree(
      cactus.bridge_tree_roots,
      0,
      score_bridge_node,
    )
    let snarl_hash = visit_snarl_tree(decomp.roots, score_snarl_site)

    total_hash = mix64(total_hash, gfa_bytes.length().to_uint64())
    total_hash = mix64(total_hash, graph.segments.length().to_uint64())
    total_hash = mix64(total_hash, graph.links.length().to_uint64())
    total_hash = mix64(total_hash, cactus.num_nets.to_uint64())
    total_hash = mix64(total_hash, cactus.total_eccs.to_uint64())
    total_hash = mix64(total_hash, decomp.chain_count.to_uint64())
    total_hash = mix64(total_hash, bt_hash)
    total_hash = mix64(total_hash, snarl_hash)
  }

  // Sanity check that real ultrabubbles, cyclic snarls, tipped snarls, and bridges were solved
  if sum_ultrabubbles == 0 ||
     sum_cyclic == 0 ||
     sum_tipped == 0 ||
     sum_bridges == 0 {
    abort("expected non-empty pangenome snarl decomposition")
  }

  total_hash = mix64(total_hash, sum_ultrabubbles.to_uint64())
  total_hash = mix64(total_hash, sum_cyclic.to_uint64())
  total_hash = mix64(total_hash, sum_tipped.to_uint64())
  mix64(total_hash, sum_bridges.to_uint64())
}
