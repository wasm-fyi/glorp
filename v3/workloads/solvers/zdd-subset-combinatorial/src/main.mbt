pub fn benchmark() -> UInt64 {
  let mut digest = 0xcbf29ce484222325UL

  for round = 0; round < 2; round = round + 1 {
    let mgr = ZddManager::new()

    // 1. N-Queens exact solution families via ZDD algebra
    let q6 = solve_n_queens_zdd(mgr, 6)
    let q7 = solve_n_queens_zdd(mgr, 7)
    let c6 = mgr.count(q6)
    let c7 = mgr.count(q7)
    if c6 != 4UL || c7 != 40UL {
      abort("N-Queens ZDD count mismatch")
    }
    digest = mix64(digest, c6)
    digest = mix64(digest, c7)

    // 2. Knight's graph independent sets on 4x4 board (16 squares)
    let k_edges_4x4 = knight_edges(4, 4)
    let k_indep = independent_sets_zdd(mgr, 16, k_edges_4x4)
    let k_indep_cnt = mgr.count(k_indep)
    let k_exact_8 = mgr.restrict_exact_size(k_indep, 8)
    let k_exact_8_cnt = mgr.count(k_exact_8)
    // A 4x4 chessboard has a 2-coloring (8 white, 8 black) so at least 2 independent sets of size 8
    if k_exact_8_cnt < 2UL {
      abort("4x4 knight independent sets of size 8 too small")
    }
    digest = mix64(digest, k_indep_cnt)
    digest = mix64(digest, k_exact_8_cnt)

    // 3. Petersen graph independent sets + algebraic set identities (union, intersect, diff, delta, join)
    let p_edges = petersen_edges_one_based()
    let p_indep = independent_sets_zdd(mgr, 10, p_edges)
    let p_sz3 = mgr.restrict_exact_size(p_indep, 3)
    let p_sz4 = mgr.restrict_exact_size(p_indep, 4)
    let p_u = mgr.union(p_sz3, p_sz4)
    let p_i = mgr.intersect(p_indep, p_u)
    if p_i != p_u {
      abort("ZDD intersection identity failed")
    }
    // Symmetric difference identity: (A ∪ B) Δ B == A \ B
    let a = mgr.restrict_max_size(p_indep, 3)
    let b = mgr.restrict_exact_size(p_indep, 2)
    let lhs = mgr.delta(mgr.union(a, b), b)
    let rhs = mgr.diff(a, b)
    if lhs != rhs {
      abort("ZDD symmetric difference identity failed")
    }
    digest = mix64(digest, mgr.count(p_indep))
    digest = mix64(digest, mgr.count(lhs))

    // 4. s-t Cutsets on 3x3 grid (9 vertices, 12 edges, corner-to-corner)
    let g_edges = grid_edges_zero_based(3, 3)
    let cuts = st_cutsets_zdd(mgr, 9, 0, 8, g_edges)
    let min_cuts = mgr.restrict_exact_size(cuts, 2)
    let (min_sz, sample_h) = mgr.sample_summary(cuts)
    if min_sz != 2 {
      abort("3x3 grid min s-t cut size must be 2")
    }
    digest = mix64(digest, mgr.count(cuts))
    digest = mix64(digest, mgr.count(min_cuts))
    digest = mix64(digest, sample_h)

    // 5. Cross-product join of two disjoint families
    let j = mgr.join(q6, mgr.restrict_exact_size(p_indep, 4))
    let (j_sz, j_h) = mgr.sample_summary(j)
    digest = mix64(digest, mgr.count(j))
    digest = mix64(digest, j_sz.to_uint64())
    digest = mix64(digest, j_h)
    digest = mix64(digest, mgr.nodes.length().to_uint64())
    digest = mix64(digest, mgr.cache_hits.to_uint64())
  }

  digest
}
