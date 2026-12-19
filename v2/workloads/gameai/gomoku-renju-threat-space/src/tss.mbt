pub const TT_SIZE : Int = 16384

pub const TT_MASK : Int = 16383

pub const TT_EMPTY : Int = 0

pub const TT_WIN : Int = 1

pub const TT_FAIL : Int = 2

pub struct TTEntry {
  mut key : UInt64
  mut res : Int
  mut best_sq : Int
  mut depth : Int
  mut allow_three : Bool
}

pub struct ThreatNode {
  gain : Int
  cost0 : Int
  cost1 : Int
  cost2 : Int
  cost_count : Int
  tier : Int
  parent_idx : Int
  depth : Int
}

pub struct TSSResult {
  found : Bool
  win_move : Int
  proof_depth : Int
  nodes_searched : Int
  graph_nodes : Int
  independent_pairs : Int
}

pub struct ThreatSolver {
  tt : FixedArray[TTEntry]
  graph : Array[ThreatNode]
  mut nodes : Int
}

pub fn ThreatSolver::new() -> ThreatSolver {
  let tt = FixedArray::makei(TT_SIZE, fn(_i) {
    { key: 0UL, res: TT_EMPTY, best_sq: -1, depth: -1, allow_three: false }
  })
  { tt, graph: [], nodes: 0 }
}

pub fn ThreatSolver::reset_tt(self : ThreatSolver) -> Unit {
  for i = 0; i < TT_SIZE; i = i + 1 {
    self.tt[i].res = TT_EMPTY
    self.tt[i].depth = -1
  }
  self.graph.clear()
  self.nodes = 0
}

fn ThreatSolver::tt_probe(
  self : ThreatSolver,
  key : UInt64,
  depth : Int,
  allow_three : Bool,
) -> (Int, Int) {
  let idx = (key & TT_MASK.to_uint64()).to_int()
  let e = self.tt[idx]
  if e.res != TT_EMPTY && e.key == key && e.allow_three == allow_three {
    if e.res == TT_WIN {
      return (TT_WIN, e.best_sq)
    }
    if e.depth >= depth {
      return (TT_FAIL, -1)
    }
  }
  (TT_EMPTY, -1)
}

fn ThreatSolver::tt_store(
  self : ThreatSolver,
  key : UInt64,
  res : Int,
  best_sq : Int,
  depth : Int,
  allow_three : Bool,
) -> Unit {
  let idx = (key & TT_MASK.to_uint64()).to_int()
  let e = self.tt[idx]
  e.key = key
  e.res = res
  e.best_sq = best_sq
  e.depth = depth
  e.allow_three = allow_three
}

/// Checks if two threat nodes in the dependency graph have completely disjoint
/// gain/cost footprints (enabling threat-combination without re-searching).
fn threats_disjoint(a : ThreatNode, b : ThreatNode) -> Bool {
  if a.gain == b.gain || a.gain == b.cost0 || a.gain == b.cost1 || a.gain == b.cost2 {
    return false
  }
  if b.gain == a.cost0 || b.gain == a.cost1 || b.gain == a.cost2 {
    return false
  }
  true
}

/// Recursive dependency-driven VCF/VCT attacker search.
/// Returns winning first move >= 0 if attacker has a forced win within `depth_rem`, else -1.
fn ThreatSolver::search_attack(
  self : ThreatSolver,
  b : Board,
  attacker : Int,
  depth_rem : Int,
  allow_three : Bool,
  parent_graph_idx : Int,
  cur_ply : Int,
) -> Int {
  self.nodes = self.nodes + 1
  if depth_rem <= 0 {
    return -1
  }

  let zkey = b.zhash ^ (attacker.to_uint64() * 0x9E3779B97F4A7C15UL)
  let (tt_res, tt_sq) = self.tt_probe(zkey, depth_rem, allow_three)
  if tt_res == TT_WIN {
    return tt_sq
  }
  if tt_res == TT_FAIL {
    return -1
  }

  let defender = opponent_of(attacker)

  // Step 1: Collect attacker's immediate winning moves (Five) and threats.
  let min_tier = if allow_three { THREAT_OPEN_THREE } else { THREAT_FOUR }
  let atk_threats = collect_threats(b, attacker, min_tier)

  if atk_threats.length() > 0 && atk_threats[0].tier == THREAT_FIVE {
    let wsq = atk_threats[0].gain
    self.tt_store(zkey, TT_WIN, wsq, depth_rem, allow_three)
    return wsq
  }

  // Step 2: Check if defender already has an immediate Five-in-1 threat!
  let opp_fives = collect_threats(b, defender, THREAT_FIVE)
  if opp_fives.length() >= 2 {
    // Opponent threatens multiple Fives -> attacker cannot block all without an immediate Five.
    self.tt_store(zkey, TT_FAIL, -1, depth_rem, allow_three)
    return -1
  }
  if opp_fives.length() == 1 {
    // Attacker MUST block at opp_fives[0].gain! Does blocking still create a winning threat?
    let block_sq = opp_fives[0].gain
    if is_renju_forbidden(b, block_sq, attacker) {
      self.tt_store(zkey, TT_FAIL, -1, depth_rem, allow_three)
      return -1
    }
    let tm = evaluate_move_threat(b, block_sq, attacker)
    if tm.tier >= THREAT_OPEN_FOUR {
      self.tt_store(zkey, TT_WIN, block_sq, depth_rem, allow_three)
      return block_sq
    }
    if tm.tier >= min_tier && depth_rem >= 3 {
      let ok = self.try_threat_move(
        b, attacker, tm, depth_rem, allow_three, parent_graph_idx, cur_ply,
      )
      if ok {
        self.tt_store(zkey, TT_WIN, block_sq, depth_rem, allow_three)
        return block_sq
      }
    }
    self.tt_store(zkey, TT_FAIL, -1, depth_rem, allow_three)
    return -1
  }

  // Step 3: If attacker has an Open Four (unstoppable since opponent has no Five), win immediately!
  if atk_threats.length() > 0 && atk_threats[0].tier == THREAT_OPEN_FOUR {
    let wsq = atk_threats[0].gain
    self.tt_store(zkey, TT_WIN, wsq, depth_rem, allow_three)
    return wsq
  }

  // Step 4: If opponent already has an Open Four threat, only Fours (counter-attack) can be played!
  let opp_open_fours = collect_threats(b, defender, THREAT_OPEN_FOUR)
  let opp_has_open4 = opp_open_fours.length() > 0

  let max_cands = if allow_three { 14 } else { 10 }
  let limit = if atk_threats.length() < max_cands {
    atk_threats.length()
  } else {
    max_cands
  }

  for i = 0; i < limit; i = i + 1 {
    let tm = atk_threats[i]
    if opp_has_open4 && tm.tier < THREAT_FOUR {
      continue
    }
    if tm.tier == THREAT_OPEN_THREE && depth_rem < 3 {
      continue
    }
    if self.try_threat_move(
      b, attacker, tm, depth_rem, allow_three, parent_graph_idx, cur_ply,
    ) {
      self.tt_store(zkey, TT_WIN, tm.gain, depth_rem, allow_three)
      return tm.gain
    }
  }

  self.tt_store(zkey, TT_FAIL, -1, depth_rem, allow_three)
  -1
}

fn ThreatSolver::try_threat_move(
  self : ThreatSolver,
  b : Board,
  attacker : Int,
  tm : ThreatMove,
  depth_rem : Int,
  allow_three : Bool,
  parent_graph_idx : Int,
  cur_ply : Int,
) -> Bool {
  let defender = opponent_of(attacker)
  let g_idx = self.graph.length()
  self.graph.push({
    gain: tm.gain,
    cost0: tm.cost0,
    cost1: tm.cost1,
    cost2: tm.cost2,
    cost_count: tm.cost_count,
    tier: tm.tier,
    parent_idx: parent_graph_idx,
    depth: cur_ply,
  })

  b.place(tm.gain, attacker)

  // Check if after playing tm.gain, attacker now has 2+ simultaneous Five threats (double threat!).
  let post_fives = collect_threats(b, attacker, THREAT_FIVE)
  if post_fives.length() >= 2 {
    b.place(tm.gain, STONE_EMPTY)
    return true
  }

  // Collect all forced defense squares.
  let def_moves : Array[Int] = []
  if tm.cost0 >= 0 && b.cells[tm.cost0] == STONE_EMPTY {
    def_moves.push(tm.cost0)
  }
  if tm.cost1 >= 0 && b.cells[tm.cost1] == STONE_EMPTY {
    def_moves.push(tm.cost1)
  }
  if tm.cost2 >= 0 && b.cells[tm.cost2] == STONE_EMPTY {
    def_moves.push(tm.cost2)
  }

  // If attacker played an Open Three (not a Four), defender can also try counter-Fours (or Five)!
  if tm.tier == THREAT_OPEN_THREE {
    let counter_fours = collect_threats(b, defender, THREAT_FOUR)
    let cf_lim = if counter_fours.length() < 4 {
      counter_fours.length()
    } else {
      4
    }
    for ci = 0; ci < cf_lim; ci = ci + 1 {
      let csq = counter_fours[ci].gain
      let mut dup = false
      for di = 0; di < def_moves.length(); di = di + 1 {
        if def_moves[di] == csq {
          dup = true
          break
        }
      }
      if !dup {
        def_moves.push(csq)
      }
    }
  }

  if def_moves.length() == 0 {
    b.place(tm.gain, STONE_EMPTY)
    return true
  }

  let mut all_refuted = true
  for di = 0; di < def_moves.length(); di = di + 1 {
    let dsq = def_moves[di]
    if is_renju_forbidden(b, dsq, defender) {
      continue
    }
    b.place(dsq, defender)
    // Check if defender won immediately with a 5-in-a-row!
    let d_five = evaluate_move_threat(b, dsq, defender)
    let next_win = if has_five_in_row(b, defender) || d_five.tier == THREAT_FIVE {
      -1
    } else {
      self.search_attack(
        b, attacker, depth_rem - 2, allow_three, g_idx, cur_ply + 2,
      )
    }
    b.place(dsq, STONE_EMPTY)
    if next_win < 0 {
      all_refuted = false
      break
    }
  }

  b.place(tm.gain, STONE_EMPTY)
  all_refuted
}

/// Solves a 15x15 Gomoku/Renju position via iterative-deepening VCF then VCT threat-space search.
pub fn ThreatSolver::solve(
  self : ThreatSolver,
  b : Board,
  attacker : Int,
  max_depth : Int,
  allow_three : Bool,
) -> TSSResult {
  self.reset_tt()

  // Iterative deepening on odd ply limits (1, 3, 5, ..., max_depth).
  let mut d = 1
  while d <= max_depth {
    let w = self.search_attack(b, attacker, d, allow_three, -1, 0)
    if w >= 0 {
      // Count disjoint independent threat pairs recorded in the dependency graph.
      let gn = self.graph.length()
      let lim = if gn < 32 { gn } else { 32 }
      let mut indep = 0
      for i = 0; i < lim; i = i + 1 {
        for j = i + 1; j < lim; j = j + 1 {
          if threats_disjoint(self.graph[i], self.graph[j]) {
            indep = indep + 1
          }
        }
      }
      return {
        found: true,
        win_move: w,
        proof_depth: d,
        nodes_searched: self.nodes,
        graph_nodes: gn,
        independent_pairs: indep,
      }
    }
    d = d + 2
  }

  {
    found: false,
    win_move: -1,
    proof_depth: max_depth,
    nodes_searched: self.nodes,
    graph_nodes: self.graph.length(),
    independent_pairs: 0,
  }
}
