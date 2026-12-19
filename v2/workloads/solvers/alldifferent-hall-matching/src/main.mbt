fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  // 1. Hard 9x9 Sudoku #1 (Arto Inkala "AI Escargot" - heavy AllDifferent propagation)
  let escargot = [
    1, 0, 0, 0, 0, 7, 0, 9, 0,
    0, 3, 0, 0, 2, 0, 0, 0, 8,
    0, 0, 9, 6, 0, 0, 5, 0, 0,
    0, 0, 5, 3, 0, 0, 9, 0, 0,
    0, 1, 0, 0, 8, 0, 0, 0, 2,
    6, 0, 0, 0, 0, 4, 0, 0, 0,
    3, 0, 0, 0, 0, 0, 0, 1, 0,
    0, 4, 0, 0, 0, 0, 0, 0, 7,
    0, 0, 7, 0, 0, 0, 3, 0, 0,
  ]

  // 2. Hard 9x9 Sudoku #2 (17-clue minimal Sudoku)
  let minimal17 = [
    0, 0, 0, 0, 0, 0, 0, 1, 0,
    4, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 2, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 5, 0, 4, 0, 7,
    0, 0, 8, 0, 0, 0, 3, 0, 0,
    0, 0, 1, 0, 9, 0, 0, 0, 0,
    3, 0, 0, 4, 0, 0, 2, 0, 0,
    0, 5, 0, 1, 0, 0, 0, 0, 0,
    0, 0, 0, 8, 0, 6, 0, 0, 0,
  ]

  let instances : Array[CspInstance] = [
    build_sudoku_instance(1, escargot),
    build_sudoku_instance(2, minimal17),
    build_latin_qwh_instance(3, 9, 0xA11D1FF0_0001UL),
    build_latin_qwh_instance(4, 10, 0xA11D1FF0_0002UL),
    build_nqueens_instance(5, 18),
    build_nqueens_instance(6, 22),
    build_clique_timetable(7, 24, 12, 0xC1190E00_0003UL),
    build_clique_timetable(8, 30, 14, 0xC1190E00_0004UL),
  ]

  for idx = 0; idx < instances.length(); idx = idx + 1 {
    let inst = instances[idx]
    let (ok, sol, stats) = solve_csp(inst)
    if !ok || !verify_solution(inst, sol) {
      return 0xDEAD_0000_0000_0000UL | inst.name_id.to_uint64()
    }
    h = fnv1a_u64(h, inst.name_id.to_uint64())
    h = fnv1a_u64(h, stats.hk_calls.to_uint64())
    h = fnv1a_u64(h, stats.scc_calls.to_uint64())
    h = fnv1a_u64(h, stats.pruned_edges.to_uint64())
    h = fnv1a_u64(h, stats.binary_pruned.to_uint64())
    h = fnv1a_u64(h, stats.nodes.to_uint64())
    h = fnv1a_u64(h, stats.backtracks.to_uint64())
    h = fnv1a_u64(h, stats.max_scc_count.to_uint64())
    for vi = 0; vi < sol.length(); vi = vi + 1 {
      h = fnv1a_u64(h, sol[vi].to_uint64())
    }
  }
  h
}
