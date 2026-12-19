fn fnv1a_u64(h_in : UInt64, v_in : UInt64) -> UInt64 {
  let mut h = h_in
  let mut v = v_in
  for _i = 0; _i < 8; _i = _i + 1 {
    h = (h ^ (v & 0xFFUL)) * 1099511628211UL
    v = v >> 8
  }
  h
}

fn splitmix64_m(state : UInt64) -> UInt64 {
  let mut z = state + 0x9e3779b97f4a7c15UL
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

/// Generates a deterministic tactical midgame Gomoku board via local threat play.
fn generate_tactical_board(b : Board, seed_in : UInt64, plies : Int) -> Unit {
  b.clear(false)
  b.place(rc_to_sq(7, 7), STONE_BLACK)
  let mut s = seed_in
  let mut turn = STONE_WHITE

  for _p = 0; _p < plies; _p = _p + 1 {
    let mut best_sq = -1
    let mut best_val = -1
    for sq = 0; sq < BOARD_CELLS; sq = sq + 1 {
      if b.cells[sq] != STONE_EMPTY || !has_neighbor_within2(b, sq) {
        continue
      }
      let own_tm = evaluate_move_threat(b, sq, turn)
      let opp_tm = evaluate_move_threat(b, sq, opponent_of(turn))
      s = splitmix64_m(s)
      let jitter = (s & 31UL).to_int()
      let mut val = own_tm.score + (opp_tm.score * 3) / 4 + jitter
      let r = sq_row(sq)
      let c = sq_col(sq)
      let dist = (if r > 7 { r - 7 } else { 7 - r }) +
        (if c > 7 { c - 7 } else { 7 - c })
      val = val + (16 - dist)
      if val > best_val {
        best_val = val
        best_sq = sq
      }
    }
    if best_sq < 0 {
      break
    }
    b.place(best_sq, turn)
    if has_five_in_row(b, turn) {
      b.place(best_sq, STONE_EMPTY)
      break
    }
    turn = opponent_of(turn)
  }
}

pub fn benchmark() -> UInt64 {
  let b = Board::new(false)
  let solver = ThreatSolver::new()
  let puzzles = build_puzzle_suite()

  let mut hash = 14695981039346656037UL

  // Phase 1: Solve curated Gomoku/Renju VCF & VCT tsumego puzzle suite.
  for i = 0; i < puzzles.length(); i = i + 1 {
    let p = puzzles[i]
    load_puzzle(b, p)
    let res = solver.solve(b, p.attacker, p.max_depth, p.allow_three)
    if p.expect_win && !res.found {
      return 0xDEAD0000UL | i.to_uint64()
    }
    if !p.expect_win && res.found {
      return 0xDEAD1000UL | i.to_uint64()
    }
    hash = fnv1a_u64(hash, if res.found { 1UL } else { 0UL })
    hash = fnv1a_u64(hash, res.win_move.to_uint64())
    hash = fnv1a_u64(hash, res.proof_depth.to_uint64())
    hash = fnv1a_u64(hash, res.nodes_searched.to_uint64())
    hash = fnv1a_u64(hash, res.graph_nodes.to_uint64())
    hash = fnv1a_u64(hash, res.independent_pairs.to_uint64())
  }

  // Phase 2: Procedural midgame battles analyzed with both VCF and VCT + Renju rules.
  for g = 0; g < 6; g = g + 1 {
    let seed = 0x6060202600000100UL + g.to_uint64() * 0x9E37UL
    generate_tactical_board(b, seed, 18 + g * 2)

    let vcf_b = solver.solve(b, STONE_BLACK, 9, false)
    let vct_b = solver.solve(b, STONE_BLACK, 7, true)
    let vcf_w = solver.solve(b, STONE_WHITE, 9, false)
    let vct_w = solver.solve(b, STONE_WHITE, 7, true)

    hash = fnv1a_u64(hash, b.zhash)
    hash = fnv1a_u64(hash, vcf_b.win_move.to_uint64() + 2UL)
    hash = fnv1a_u64(hash, vct_b.win_move.to_uint64() + 2UL)
    hash = fnv1a_u64(hash, vcf_w.win_move.to_uint64() + 2UL)
    hash = fnv1a_u64(hash, vct_w.win_move.to_uint64() + 2UL)
    hash = fnv1a_u64(hash, vct_b.nodes_searched.to_uint64())
    hash = fnv1a_u64(hash, vct_w.nodes_searched.to_uint64())

    // Also count Renju forbidden squares for Black across empty board intersections.
    b.renju_rules = true
    let mut forbidden_cnt = 0
    for sq = 0; sq < BOARD_CELLS; sq = sq + 1 {
      if b.cells[sq] == STONE_EMPTY && is_renju_forbidden(b, sq, STONE_BLACK) {
        forbidden_cnt = forbidden_cnt + 1
      }
    }
    hash = fnv1a_u64(hash, forbidden_cnt.to_uint64())
  }

  hash
}
