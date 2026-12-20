///|
/// MCTS-UCT + RAVE (Rapid Action Value Estimation) Search Tree in WasmGC.
/// Exercises Wasm 3.0 GC structs, resizable arrays, typed function references
/// (prior heuristic closure), and multi-value tuple returns.
priv struct MctsNode {
  move_pt : Int
  mover_color : Int // color that played `move_pt` to reach this node
  mut visits : Int
  mut wins : Double
  mut rave_visits : Int
  mut rave_wins : Double
  prior : Double
  children : Array[MctsNode]
  untried : Array[Int]
  is_terminal : Bool
}

///|
fn MctsNode::new(
  move_pt : Int,
  mover_color : Int,
  prior : Double,
  board : GoBoard,
  geom : BoardGeom,
  ztab : ZobristTable,
  check_superko : Bool,
) -> MctsNode {
  let untried : Array[Int] = []
  let is_terminal = board.passes >= 2
  if !is_terminal {
    let color = board.to_play
    for pt = 0; pt < num_points; pt = pt + 1 {
      if board.stones[pt] == empty_cell &&
        !board.is_true_eye(pt, color, geom) &&
        board.is_legal_play(pt, geom, ztab, check_superko) {
        untried.push(pt)
      }
    }
    if untried.length() == 0 {
      untried.push(pass_move)
    }
  }
  {
    move_pt,
    mover_color,
    visits: 0,
    wins: 0.0,
    rave_visits: 0,
    rave_wins: 0.0,
    prior,
    children: [],
    untried,
    is_terminal,
  }
}

///|
/// Domain heuristic prior evaluator passed as a typed function reference into MCTS.
fn go_9x9_prior(board : GoBoard, pt : Int, geom : BoardGeom) -> Double {
  if pt == pass_move {
    return -0.5
  }
  let r = pt / board_size
  let c = pt % board_size
  let mut score = 0.0

  // Prefer 3rd/4th line opening influence and tengen; penalize 1st line early
  let dr = if r < board_size - 1 - r { r } else { board_size - 1 - r }
  let dc = if c < board_size - 1 - c { c } else { board_size - 1 - c }
  if (dr == 2 || dr == 3) && (dc == 2 || dc == 3) {
    score = score + 0.45
  } else if dr == 4 && dc == 4 {
    score = score + 0.50
  } else if dr == 0 || dc == 0 {
    score = score - 0.35
  }

  let color = board.to_play
  let opp = opp_color(color)
  let nc = geom.nbr_count[pt]
  for k = 0; k < nc; k = k + 1 {
    let nb = geom.nbrs[pt * 4 + k]
    let st = board.stones[nb]
    if st == opp {
      let nr = board.find_root(nb)
      let libs = board.chain_liberties(nr)
      if libs == 1 {
        score = score + 1.8 // Capture!
      } else if libs == 2 {
        score = score + 0.6 // Put opponent in atari
      }
    } else if st == color {
      let nr = board.find_root(nb)
      if board.chain_liberties(nr) == 1 {
        score = score + 1.4 // Escape atari!
      }
    }
  }

  // Local proximity to last move
  let lm = board.last_move
  if lm >= 0 && lm < num_points {
    let lr = lm / board_size
    let lc = lm % board_size
    let dist = (if r > lr { r - lr } else { lr - r }) +
      (if c > lc { c - lc } else { lc - c })
    if dist <= 2 {
      score = score + 0.55
    } else if dist == 3 {
      score = score + 0.25
    }
  }
  score
}

///|
priv struct MctsEngine {
  geom : BoardGeom
  ztab : ZobristTable
  komi_x2 : Int
  uct_c : Double
  rave_bias : Double
  prior_fn : (GoBoard, Int, BoardGeom) -> Double
}

///|
fn MctsEngine::new(
  geom : BoardGeom,
  ztab : ZobristTable,
  komi_x2 : Int,
  prior_fn : (GoBoard, Int, BoardGeom) -> Double,
) -> MctsEngine {
  { geom, ztab, komi_x2, uct_c: 0.72, rave_bias: 0.025, prior_fn }
}

///|
/// Select best child using Silver-Gelly UCT + RAVE + progressive prior bias.
fn MctsEngine::select_child(self : MctsEngine, node : MctsNode) -> MctsNode {
  let parent_n = if node.visits > 1 { node.visits.to_double() } else { 1.0 }
  let log_n = @math.ln(parent_n)
  let b2_4 = 4.0 * self.rave_bias * self.rave_bias

  let mut best = node.children[0]
  let mut best_val = -1.0e18

  for i = 0; i < node.children.length(); i = i + 1 {
    let ch = node.children[i]
    let n = ch.visits.to_double()
    let q_uct = if ch.visits > 0 { ch.wins / n } else { 0.5 }
    let nr = ch.rave_visits.to_double()
    let q_rave = if ch.rave_visits > 0 { ch.rave_wins / nr } else { 0.5 }

    let beta = if ch.rave_visits > 0 {
      nr / (n + nr + b2_4 * n * nr)
    } else {
      0.0
    }
    let blended = (1.0 - beta) * q_uct + beta * q_rave
    let explore = self.uct_c * (log_n / (n + 1.0)).sqrt()
    let prog_prior = ch.prior / (1.0 + n)
    let val = blended + explore + 0.35 * prog_prior
    if val > best_val {
      best_val = val
      best = ch
    }
  }
  best
}

///|
/// Expand highest-prior untried move from `node` and advance `sim` board.
fn MctsEngine::expand_node(
  self : MctsEngine,
  node : MctsNode,
  sim : GoBoard,
  depth : Int,
) -> MctsNode {
  let n_un = node.untried.length()
  let mut best_idx = 0
  let mut best_p = -1.0e18
  for i = 0; i < n_un; i = i + 1 {
    let pt = node.untried[i]
    let p = (self.prior_fn)(sim, pt, self.geom)
    if p > best_p {
      best_p = p
      best_idx = i
    }
  }
  let chosen_pt = node.untried[best_idx]
  // Swap-remove O(1)
  let last_pt = node.untried[n_un - 1]
  node.untried[best_idx] = last_pt
  let _ = node.untried.pop()

  let mover = sim.to_play
  let check_sko = depth < 3
  let _ = sim.play_move(chosen_pt, self.geom, self.ztab, check_sko)
  let child = MctsNode::new(
    chosen_pt,
    mover,
    best_p,
    sim,
    self.geom,
    self.ztab,
    false,
  )
  node.children.push(child)
  child
}

///|
/// Run `num_playouts` of MCTS-UCT+RAVE from `root_board`.
/// Returns (best_move, best_winrate, total_nodes_created) via Wasm multi-value.
fn MctsEngine::search(
  self : MctsEngine,
  root_board : GoBoard,
  num_playouts : Int,
  rng : Rng,
) -> (Int, Double, Int) {
  let root = MctsNode::new(
    root_board.last_move,
    opp_color(root_board.to_play),
    0.0,
    root_board,
    self.geom,
    self.ztab,
    true,
  )
  let mut total_nodes = 1
  let path : Array[MctsNode] = []

  for _iter = 0; _iter < num_playouts; _iter = _iter + 1 {
    path.clear()
    let sim = root_board.clone(false)
    let mut node = root
    path.push(node)
    let mut depth = 0

    // 1. Selection
    while node.untried.length() == 0 && node.children.length() > 0 && !node.is_terminal {
      node = self.select_child(node)
      let _ = sim.play_move(node.move_pt, self.geom, self.ztab, false)
      path.push(node)
      depth = depth + 1
    }

    // 2. Expansion
    if node.untried.length() > 0 && !node.is_terminal {
      node = self.expand_node(node, sim, depth)
      path.push(node)
      total_nodes = total_nodes + 1
    }

    // 3. Heavy tactical playout with AMAF tracking
    let res = run_heavy_playout(sim, self.geom, self.ztab, rng, self.komi_x2)

    // 4. Backpropagation (UCT + RAVE sibling AMAF updates)
    for p_idx = 0; p_idx < path.length(); p_idx = p_idx + 1 {
      let cur = path[p_idx]
      cur.visits = cur.visits + 1
      let won = if cur.mover_color == black_stone {
        res.black_won
      } else {
        !res.black_won
      }
      if won {
        // Small dynamic-komi score margin tie-break (0.98..1.02)
        let margin_bonus = if res.score_diff_x2 > 20 || res.score_diff_x2 < -20 {
          0.015
        } else {
          0.0
        }
        cur.wins = cur.wins + 1.0 + margin_bonus
      }

      // Update RAVE statistics for all children of `cur` matching AMAF moves
      let n_ch = cur.children.length()
      for c_idx = 0; c_idx < n_ch; c_idx = c_idx + 1 {
        let ch = cur.children[c_idx]
        if ch.move_pt < num_points {
          let hit = if ch.mover_color == black_stone {
            res.amaf_black[ch.move_pt] == 1
          } else {
            res.amaf_white[ch.move_pt] == 1
          }
          if hit {
            ch.rave_visits = ch.rave_visits + 1
            let ch_won = if ch.mover_color == black_stone {
              res.black_won
            } else {
              !res.black_won
            }
            if ch_won {
              ch.rave_wins = ch.rave_wins + 1.0
            }
          }
        }
      }
    }
  }

  // Pick robust child (most visits, tie-break by win rate)
  if root.children.length() == 0 {
    return (pass_move, 0.5, total_nodes)
  }
  let mut best = root.children[0]
  for i = 1; i < root.children.length(); i = i + 1 {
    let ch = root.children[i]
    if ch.visits > best.visits ||
      (ch.visits == best.visits && ch.wins > best.wins) {
      best = ch
    }
  }
  let wr = if best.visits > 0 { best.wins / best.visits.to_double() } else { 0.5 }
  (best.move_pt, wr, total_nodes)
}
