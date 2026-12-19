///|
/// Heavy tactical playout engine with local atari save/capture, 3x3 pattern urgency,
/// eye-preservation, and AMAF tracking for RAVE backpropagation.
priv struct PlayoutResult {
  black_won : Bool
  score_diff_x2 : Int
  amaf_black : FixedArray[Int] // 1 if Black played pt first, else 0
  amaf_white : FixedArray[Int] // 1 if White played pt first, else 0
}

///|
/// Local 3x3 tactical urgency score around last move (atari capture/save, hane, cut).
fn local_tactical_move(
  board : GoBoard,
  geom : BoardGeom,
  ztab : ZobristTable,
  rng : Rng,
) -> Int {
  let lm = board.last_move
  if lm < 0 || lm >= num_points {
    return -1
  }
  let color = board.to_play
  let opp = opp_color(color)

  // 1. Check tactical atari around last move: capture opp in atari or save friendly in atari
  let nc = geom.nbr_count[lm]
  let mut best_pt = -1
  let mut best_prio = 0

  for k = 0; k < nc; k = k + 1 {
    let nb = geom.nbrs[lm * 4 + k]
    let st = board.stones[nb]
    if st == color {
      let nr = board.find_root(nb)
      if board.chain_liberties(nr) == 1 {
        let lib = board.single_liberty(nr)
        if lib >= 0 && board.is_legal_play(lib, geom, ztab, false) {
          let prio = 20 + board.chain_size[nr] * 3
          if prio > best_prio {
            best_prio = prio
            best_pt = lib
          }
        }
      }
    }
  }

  // Check if last_move's own chain is in atari -> capture it immediately!
  if board.stones[lm] == opp {
    let lr = board.find_root(lm)
    if board.chain_liberties(lr) == 1 {
      let cap = board.single_liberty(lr)
      if cap >= 0 && board.is_legal_play(cap, geom, ztab, false) {
        let prio = 25 + board.chain_size[lr] * 4
        if prio > best_prio {
          best_prio = prio
          best_pt = cap
        }
      }
    }
  }
  if best_pt >= 0 {
    return best_pt
  }

  // 2. Local 3x3 attachment / hane / diagonal response (with 60% probability)
  if rng.next_int(10) < 6 {
    let mut cand_count = 0
    let cands = FixedArray::make(8, -1)
    for k = 0; k < nc; k = k + 1 {
      let nb = geom.nbrs[lm * 4 + k]
      if board.stones[nb] == empty_cell &&
        !board.is_true_eye(nb, color, geom) &&
        board.is_legal_play(nb, geom, ztab, false) {
        cands[cand_count] = nb
        cand_count = cand_count + 1
      }
    }
    let dc = geom.diag_count[lm]
    for k = 0; k < dc; k = k + 1 {
      let dg = geom.diags[lm * 4 + k]
      if board.stones[dg] == empty_cell &&
        !board.is_true_eye(dg, color, geom) &&
        board.is_legal_play(dg, geom, ztab, false) {
        cands[cand_count] = dg
        cand_count = cand_count + 1
      }
    }
    if cand_count > 0 {
      return cands[rng.next_int(cand_count)]
    }
  }
  -1
}

///|
/// Select a fast semi-random non-eye-filling move for playout progression.
fn select_playout_move(
  board : GoBoard,
  geom : BoardGeom,
  ztab : ZobristTable,
  rng : Rng,
) -> Int {
  let tac = local_tactical_move(board, geom, ztab, rng)
  if tac >= 0 {
    return tac
  }
  let color = board.to_play
  let start = rng.next_int(num_points)
  let mut idx = start
  for _step = 0; _step < num_points; _step = _step + 1 {
    if board.stones[idx] == empty_cell && !board.is_true_eye(idx, color, geom) {
      if board.is_legal_play(idx, geom, ztab, false) {
        return idx
      }
    }
    idx = idx + 1
    if idx >= num_points {
      idx = 0
    }
  }
  pass_move
}

///|
/// Run a complete heavy playout from `sim` until two consecutive passes or move cap,
/// returning Tromp-Taylor winner + AMAF first-play arrays for RAVE updates.
fn run_heavy_playout(
  sim : GoBoard,
  geom : BoardGeom,
  ztab : ZobristTable,
  rng : Rng,
  komi_x2 : Int,
) -> PlayoutResult {
  let amaf_black = FixedArray::make(num_points, 0)
  let amaf_white = FixedArray::make(num_points, 0)
  let seen = FixedArray::make(num_points, 0)

  let max_plies = 135
  let mut ply = 0
  while sim.passes < 2 && ply < max_plies {
    let mover = sim.to_play
    let mv = select_playout_move(sim, geom, ztab, rng)
    let (ok, _) = sim.play_move(mv, geom, ztab, false)
    if !ok {
      let _ = sim.play_move(pass_move, geom, ztab, false)
    } else if mv < num_points && seen[mv] == 0 {
      seen[mv] = mover
      if mover == black_stone {
        amaf_black[mv] = 1
      } else {
        amaf_white[mv] = 1
      }
    }
    ply = ply + 1
  }

  let (_ba, _wa, diff_x2) = sim.tromp_taylor_score(geom, komi_x2)
  { black_won: diff_x2 > 0, score_diff_x2: diff_x2, amaf_black, amaf_white }
}
