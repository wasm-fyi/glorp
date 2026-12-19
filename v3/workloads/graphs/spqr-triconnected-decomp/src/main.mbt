// ============================================================================
// Exported Benchmark Entrypoint: Hopcroft-Tarjan SPQR Tree Decomposition
// ============================================================================

fn hash_spqr_tree(h0 : UInt64, tree : SpqrTree, pa : PlanarAudit) -> UInt64 {
  let mut h = h0
  h = fnv_mix_int(h, tree.n_orig)
  h = fnv_mix_int(h, tree.nodes.length())
  h = fnv_mix_int(h, tree.s_count)
  h = fnv_mix_int(h, tree.p_count)
  h = fnv_mix_int(h, tree.q_count)
  h = fnv_mix_int(h, tree.r_count)
  h = fnv_mix_int(h, tree.tree_edges)

  // Mix per-node structural invariants (kind, skeleton edge count, degree in SPQR tree)
  for i = 0; i < tree.nodes.length(); i = i + 1 {
    let node = tree.nodes[i]
    h = fnv_mix_int(h, kind_code(node.kind))
    h = fnv_mix_int(h, node.edges.length())
    h = fnv_mix_int(h, node.neighbors.length())
  }

  h = fnv_mix_int(h, if pa.all_skeletons_planar { 1 } else { 0 })
  h = fnv_mix_int(h, pa.planar_r_nodes)
  h = fnv_mix_int(h, pa.nonplanar_r_nodes)
  h = fnv_mix_int(h, pa.total_faces_verified)
  h = fnv_mix_int(h, pa.euler_checks_passed)
  h = fnv_mix(h, pa.embedding_count_hash)
  h
}

pub fn benchmark() -> UInt64 {
  let mut hash = 14695981039346656037UL
  let corpus = build_corpus()

  for gi = 0; gi < corpus.length(); gi = gi + 1 {
    let g = corpus[gi]
    if !g.is_biconnected() {
      abort("corpus graph must be biconnected")
    }
    let (ctx, raw_comps) = compute_split_components(g)
    let tree = build_spqr_tree(g, ctx, raw_comps)

    try {
      audit_spqr_tree(g, tree)
    } catch {
      NotBiconnected(_) => abort("invariant failed: NotBiconnected")
      ReconstructionMismatch(_) => abort("invariant failed: ReconstructionMismatch")
      InvalidSkeleton(_) => abort("invariant failed: InvalidSkeleton")
      NotTriconnected(_) => abort("invariant failed: NotTriconnected")
      InvalidSpqrTree(_) => abort("invariant failed: InvalidSpqrTree")
      PlanarInvariantFailed(_) => abort("invariant failed: PlanarInvariantFailed")
    }

    let pa = audit_planar_embeddings(tree)
    // Verify ground-truth planarity classification on known planar & Kuratowski/Petersen graphs:
    // Indices 0..3, 5, 6, 8, 10 are guaranteed planar; 4 (K5+K3,3), 7 (Petersen), 11 (K3,3) are non-planar.
    if (gi == 0 || gi == 1 || gi == 2 || gi == 3 || gi == 5 || gi == 6 || gi == 8 || gi == 10) && !pa.all_skeletons_planar {
      abort("known planar graph failed Tutte Euler planar embedding check")
    }
    if (gi == 4 || gi == 7 || gi == 11) && pa.all_skeletons_planar {
      abort("known non-planar graph (K5/K3,3/Petersen) falsely passed planar check")
    }
    hash = hash_spqr_tree(hash, tree, pa)
  }

  hash
}
