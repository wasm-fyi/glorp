pub const THREAT_NONE : Int = 0

pub const THREAT_OPEN_THREE : Int = 1

pub const THREAT_FOUR : Int = 2

pub const THREAT_OPEN_FOUR : Int = 3

pub const THREAT_FIVE : Int = 4

pub struct ThreatMove {
  gain : Int
  tier : Int
  cost_count : Int
  cost0 : Int
  cost1 : Int
  cost2 : Int
  score : Int
}

fn axis_delta(d : Int) -> (Int, Int) {
  if d == 0 {
    (0, 1)
  } else if d == 1 {
    (1, 0)
  } else if d == 2 {
    (1, 1)
  } else {
    (1, -1)
  }
}

/// Evaluates the threat created along axis `d` if `who` plays at `sq`,
/// returning (tier, cost_count, cost0, cost1, cost2).
fn eval_axis_threat(
  b : Board,
  sq : Int,
  d : Int,
  who : Int,
) -> (Int, Int, Int, Int, Int) {
  let r = sq_row(sq)
  let c = sq_col(sq)
  let (dr, dc) = axis_delta(d)
  let (own_mask, blk_mask) = extract_axis_bitmasks(b, r, c, d, who)

  // Check exact 5-in-a-row (or >= 5) first via sliding 5-bit windows across the 9-cell span.
  let mut max_contig = 1
  let mut k = 3
  while k >= 0 {
    if (own_mask & (1 << k)) != 0 {
      max_contig = max_contig + 1
      k = k - 1
    } else {
      break
    }
  }
  k = 5
  while k <= 8 {
    if (own_mask & (1 << k)) != 0 {
      max_contig = max_contig + 1
      k = k + 1
    } else {
      break
    }
  }
  if max_contig >= 5 {
    if b.renju_rules && who == STONE_BLACK && max_contig > 5 {
      return (THREAT_NONE, 0, -1, -1, -1)
    }
    return (THREAT_FIVE, 0, -1, -1, -1)
  }

  // Find all winning-in-1 squares along this 9-cell window (5-cell windows with 4 own stones + 1 empty).
  let mut win_sq0 = -1
  let mut win_sq1 = -1
  let mut win_cnt = 0

  for start = 0; start <= 4; start = start + 1 {
    let win_mask = 0x1F << start
    if (blk_mask & win_mask) != 0 {
      continue
    }
    let own_in_win = own_mask & win_mask
    // Count bits in own_in_win
    let mut bits = 0
    let mut empty_off = -1
    for p = start; p < start + 5; p = p + 1 {
      if (own_in_win & (1 << p)) != 0 {
        bits = bits + 1
      } else {
        empty_off = p - 4
      }
    }
    if bits == 4 && empty_off != 0 {
      // Renju overline guard for Black: ensure placing at empty_off wouldn't create 6 in a row.
      let wr = r + empty_off * dr
      let wc = c + empty_off * dc
      if wr >= 0 && wr < BOARD_N && wc >= 0 && wc < BOARD_N {
        let wsq = wr * BOARD_N + wc
        let prev_ok = if b.renju_rules && who == STONE_BLACK {
          let left_bit = start - 1
          let right_bit = start + 5
          let left_own = left_bit >= 0 && (own_mask & (1 << left_bit)) != 0
          let right_own = right_bit <= 8 && (own_mask & (1 << right_bit)) != 0
          !left_own && !right_own
        } else {
          true
        }
        if prev_ok && wsq != win_sq0 && wsq != win_sq1 {
          if win_cnt == 0 {
            win_sq0 = wsq
            win_cnt = 1
          } else if win_cnt == 1 {
            win_sq1 = wsq
            win_cnt = 2
          }
        }
      }
    }
  }

  if win_cnt >= 2 {
    return (THREAT_OPEN_FOUR, 0, -1, -1, -1)
  }
  if win_cnt == 1 {
    return (THREAT_FOUR, 1, win_sq0, -1, -1)
  }

  // Detect Open Three: a 6-cell (.XXXX. target) window where placing 1 empty stone
  // produces an unblocked Open Four (.XXXX.).
  let mut c0 = -1
  let mut c1 = -1
  let mut c2 = -1
  let mut c_cnt = 0

  for start = 0; start <= 3; start = start + 1 {
    // Require outer boundary squares (start and start+5) to be empty!
    let b_left = start
    let b_right = start + 5
    if (own_mask & (1 << b_left)) != 0 ||
      (blk_mask & (1 << b_left)) != 0 ||
      (own_mask & (1 << b_right)) != 0 ||
      (blk_mask & (1 << b_right)) != 0 {
      continue
    }
    // Check inner 4 cells (start+1 .. start+4) have 3 own and 1 empty.
    let inner_mask = 0x0F << (start + 1)
    if (blk_mask & inner_mask) != 0 {
      continue
    }
    let mut own_cnt = 0
    let mut inner_empty = -1
    for p = start + 1; p <= start + 4; p = p + 1 {
      if (own_mask & (1 << p)) != 0 {
        own_cnt = own_cnt + 1
      } else {
        inner_empty = p
      }
    }
    if own_cnt == 3 {
      // Check Renju outer guards (start-1 and start+6 must not be own stones for Black).
      let mut ok = true
      if b.renju_rules && who == STONE_BLACK {
        if start - 1 >= 0 && (own_mask & (1 << (start - 1))) != 0 {
          ok = false
        }
        if start + 6 <= 8 && (own_mask & (1 << (start + 6))) != 0 {
          ok = false
        }
      }
      if ok {
        // Defense squares are inner_empty plus the two outer open ends.
        let offs = [inner_empty - 4, b_left - 4, b_right - 4]
        for oi = 0; oi < 3; oi = oi + 1 {
          let dr_sq = r + offs[oi] * dr
          let dc_sq = c + offs[oi] * dc
          if dr_sq >= 0 && dr_sq < BOARD_N && dc_sq >= 0 && dc_sq < BOARD_N {
            let dsq = dr_sq * BOARD_N + dc_sq
            if dsq != sq && dsq != c0 && dsq != c1 && dsq != c2 {
              if c_cnt == 0 {
                c0 = dsq
                c_cnt = 1
              } else if c_cnt == 1 {
                c1 = dsq
                c_cnt = 2
              } else if c_cnt == 2 {
                c2 = dsq
                c_cnt = 3
              }
            }
          }
        }
      }
    }
  }

  if c_cnt > 0 {
    return (THREAT_OPEN_THREE, c_cnt, c0, c1, c2)
  }
  (THREAT_NONE, 0, -1, -1, -1)
}

/// Checks if playing `who` at `sq` is forbidden under Renju rules (Black only:
/// overline, double-four, or double-three).
pub fn is_renju_forbidden(b : Board, sq : Int, who : Int) -> Bool {
  if !b.renju_rules || who != STONE_BLACK {
    return false
  }
  let r = sq_row(sq)
  let c = sq_col(sq)
  let mut four_axes = 0
  let mut three_axes = 0
  for d = 0; d < 4; d = d + 1 {
    let len = count_line_len(b, r, c, d, who)
    if len == 5 {
      return false // Exact 5 wins immediately, overrides double-three/four.
    }
    if len > 5 {
      return true // Overline forbidden
    }
    let (tier, _, _, _, _) = eval_axis_threat(b, sq, d, who)
    if tier == THREAT_FOUR || tier == THREAT_OPEN_FOUR {
      four_axes = four_axes + 1
    } else if tier == THREAT_OPEN_THREE {
      three_axes = three_axes + 1
    }
  }
  four_axes >= 2 || three_axes >= 2
}

/// Evaluates the strongest combined threat created by placing `who` at `sq`.
pub fn evaluate_move_threat(b : Board, sq : Int, who : Int) -> ThreatMove {
  if is_renju_forbidden(b, sq, who) {
    return {
      gain: sq,
      tier: THREAT_NONE,
      cost_count: 0,
      cost0: -1,
      cost1: -1,
      cost2: -1,
      score: 0,
    }
  }

  let mut best_tier = THREAT_NONE
  let mut best_cc = 0
  let mut best_c0 = -1
  let mut best_c1 = -1
  let mut best_c2 = -1
  let mut four_cnt = 0
  let mut three_cnt = 0

  for d = 0; d < 4; d = d + 1 {
    let (tier, cc, c0, c1, c2) = eval_axis_threat(b, sq, d, who)
    if tier == THREAT_FIVE {
      return {
        gain: sq,
        tier: THREAT_FIVE,
        cost_count: 0,
        cost0: -1,
        cost1: -1,
        cost2: -1,
        score: 10000,
      }
    }
    if tier == THREAT_FOUR {
      four_cnt = four_cnt + 1
    } else if tier == THREAT_OPEN_THREE {
      three_cnt = three_cnt + 1
    }
    if tier > best_tier {
      best_tier = tier
      best_cc = cc
      best_c0 = c0
      best_c1 = c1
      best_c2 = c2
    }
  }

  // Double-four or Four + OpenThree or OpenFour are immediately decisive (tier = OPEN_FOUR)!
  if best_tier == THREAT_OPEN_FOUR || four_cnt >= 2 || (four_cnt >= 1 && three_cnt >= 1) {
    return {
      gain: sq,
      tier: THREAT_OPEN_FOUR,
      cost_count: 0,
      cost0: -1,
      cost1: -1,
      cost2: -1,
      score: 5000 + four_cnt * 100 + three_cnt * 50,
    }
  }

  // Non-Renju Double-Three fork is also an effective OpenFour-class fork if defender has no Four.
  if three_cnt >= 2 && (!b.renju_rules || who != STONE_BLACK) {
    return {
      gain: sq,
      tier: THREAT_OPEN_THREE,
      cost_count: best_cc,
      cost0: best_c0,
      cost1: best_c1,
      cost2: best_c2,
      score: 900 + three_cnt * 80,
    }
  }

  if best_tier == THREAT_NONE {
    return {
      gain: sq,
      tier: THREAT_NONE,
      cost_count: 0,
      cost0: -1,
      cost1: -1,
      cost2: -1,
      score: 0,
    }
  }

  let r = sq_row(sq)
  let c = sq_col(sq)
  let dist_center = (if r > 7 { r - 7 } else { 7 - r }) +
    (if c > 7 { c - 7 } else { 7 - c })
  let base_score = if best_tier == THREAT_FOUR { 600 } else { 200 }
  {
    gain: sq,
    tier: best_tier,
    cost_count: best_cc,
    cost0: best_c0,
    cost1: best_c1,
    cost2: best_c2,
    score: base_score + (20 - dist_center),
  }
}

/// Checks if `sq` is within Chebyshev distance 2 of any existing stone on the board.
pub fn has_neighbor_within2(b : Board, sq : Int) -> Bool {
  let r = sq_row(sq)
  let c = sq_col(sq)
  let r0 = if r >= 2 { r - 2 } else { 0 }
  let r1 = if r + 2 < BOARD_N { r + 2 } else { BOARD_N - 1 }
  let c0 = if c >= 2 { c - 2 } else { 0 }
  let c1 = if c + 2 < BOARD_N { c + 2 } else { BOARD_N - 1 }
  for nr = r0; nr <= r1; nr = nr + 1 {
    for nc = c0; nc <= c1; nc = nc + 1 {
      if b.cells[nr * BOARD_N + nc] != STONE_EMPTY {
        return true
      }
    }
  }
  false
}

/// Collects all candidate threat moves for `who` (sorted descending by score).
pub fn collect_threats(
  b : Board,
  who : Int,
  min_tier : Int,
) -> Array[ThreatMove] {
  let out : Array[ThreatMove] = []
  for sq = 0; sq < BOARD_CELLS; sq = sq + 1 {
    if b.cells[sq] != STONE_EMPTY {
      continue
    }
    if !has_neighbor_within2(b, sq) {
      continue
    }
    let tm = evaluate_move_threat(b, sq, who)
    if tm.tier >= min_tier {
      out.push(tm)
    }
  }
  // Insertion sort descending by score
  let n = out.length()
  for i = 1; i < n; i = i + 1 {
    let key = out[i]
    let mut j = i - 1
    while j >= 0 && out[j].score < key.score {
      out[j + 1] = out[j]
      j = j - 1
    }
    out[j + 1] = key
  }
  out
}
