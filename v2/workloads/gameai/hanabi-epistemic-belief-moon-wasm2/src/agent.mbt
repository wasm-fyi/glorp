///|
pub enum Move {
  Play(Int)              // slot index
  Discard(Int)           // slot index
  Clue(Int, Bool, Int)   // (target_player, is_color, value)
}

///|
fn count_bits(m : UInt) -> Int {
  let mut x = m
  let mut c = 0
  while x != 0U {
    x = x & (x - 1U)
    c = c + 1
  }
  c
}

///|
fn score_candidate_clue(
  target_belief : PlayerBelief,
  target_hand : Array[Int],
  fireworks : Array[Int],
  discard_counts : Array[Int],
  is_color : Bool,
  value : Int,
) -> Double {
  let cm = if is_color { color_mask(value) } else { rank_mask(value) }
  let chop = find_chop_slot(target_belief, target_hand.length())
  let mut touches = 0
  let mut new_touches = 0
  let mut info_bits_saved = 0
  let mut score = 0.0
  let mut touches_trash = false

  for s = 0; s < target_hand.length(); s = s + 1 {
    let card = target_hand[s]
    let matches = if is_color {
      card_color(card) == value
    } else {
      card_rank(card) == value
    }
    let old_m = target_belief.slots[s].mask
    let new_m = if matches { old_m & cm } else { old_m & cm.lnot() }
    let delta_bits = count_bits(old_m) - count_bits(new_m)
    info_bits_saved = info_bits_saved + delta_bits

    if matches {
      touches = touches + 1
      let col = card_color(card)
      let r = card_rank(card)
      let is_play = r == fireworks[col]
      let is_dead = is_color_dead(col, r, fireworks[col], discard_counts)
      let is_crit = !is_dead && card_multiplicity(r) - discard_counts[card] <= 1

      if !target_belief.slots[s].touched {
        new_touches = new_touches + 1
        if is_play {
          score = score + 14.0 + (4 - r).to_double() * 0.6
        } else if s == chop && (r == 4 || is_crit) {
          score = score + 12.0
        } else if is_dead {
          touches_trash = true
          score = score - 6.0
        } else if r == fireworks[col] + 1 {
          score = score + 5.0
        } else {
          score = score + 1.5
        }
      } else if delta_bits > 0 && is_play {
        score = score + 4.5
      }
    }
  }

  if touches == 0 {
    return -1000.0
  }
  if new_touches == 0 && info_bits_saved < 4 {
    return -50.0
  }
  if touches_trash && new_touches == 1 {
    score = score - 5.0
  }
  score + info_bits_saved.to_double() * 0.35
}

///|
pub fn choose_action(
  player : Int,
  hands : Array[Array[Int]],
  beliefs : Array[PlayerBelief],
  fireworks : Array[Int],
  discard_counts : Array[Int],
  clues : Int,
  fuses : Int,
  deck_rem : Int,
) -> Move {
  let my_hand = hands[player]
  let my_bel = beliefs[player]
  let unseen = compute_unseen_counts(fireworks, discard_counts, hands, player)
  let eff_masks = refine_masks(my_bel, unseen)

  // 1. Check guaranteed plays or finesse-prompted plays
  let mut best_play_slot = -1
  let mut best_play_score = -1.0
  for s = 0; s < my_hand.length(); s = s + 1 {
    let prob = evaluate_slot_prob(eff_masks[s], fireworks, discard_counts, unseen)
    let threshold = if deck_rem <= 2 && fuses > 1 { 0.58 } else { 0.999 }
    let is_finesse = my_bel.slots[s].finesse_play
    if prob.p_play >= threshold || (is_finesse && prob.p_play > 0.0) {
      let sc = prob.p_play * 100.0 +
        (if is_finesse { 10.0 } else { 0.0 }) +
        my_bel.slots[s].age.to_double() * 0.1
      if sc > best_play_score {
        best_play_score = sc
        best_play_slot = s
      }
    }
  }
  if best_play_slot >= 0 {
    return Play(best_play_slot)
  }

  // 2. Evaluate best clue across all teammates if clue tokens available
  if clues > 0 {
    let mut best_clue : Move? = None
    let mut best_cscore = 4.0 // minimum worth-a-token threshold
    let num_p = hands.length()
    for off = 1; off < num_p; off = off + 1 {
      let tgt = (player + off) % num_p
      let tgt_hand = hands[tgt]
      let tgt_bel = beliefs[tgt]
      // Distance penalty favors immediate next player for tempo
      let tempo_bonus = (num_p - off).to_double() * 0.4

      for c = 0; c < NUM_COLORS; c = c + 1 {
        let sc = score_candidate_clue(
            tgt_bel, tgt_hand, fireworks, discard_counts, true, c,
          ) +
          tempo_bonus
        if sc > best_cscore {
          best_cscore = sc
          best_clue = Some(Clue(tgt, true, c))
        }
      }
      for r = 0; r < NUM_RANKS; r = r + 1 {
        let sc = score_candidate_clue(
            tgt_bel, tgt_hand, fireworks, discard_counts, false, r,
          ) +
          tempo_bonus
        if sc > best_cscore {
          best_cscore = sc
          best_clue = Some(Clue(tgt, false, r))
        }
      }
    }
    if best_clue is Some(mv) {
      return mv
    }
  }

  // 3. Otherwise discard safest slot (known trash first, else lowest-risk chop)
  let mut best_disc = find_chop_slot(my_bel, my_hand.length())
  let mut best_safe = -1000.0
  for s = 0; s < my_hand.length(); s = s + 1 {
    let prob = evaluate_slot_prob(eff_masks[s], fireworks, discard_counts, unseen)
    let mut safety = prob.p_trash * 50.0 - prob.p_critical * 40.0 - prob.p_play * 30.0
    if my_bel.slots[s].touched {
      safety = safety - 8.0
    }
    if my_bel.slots[s].save_marked {
      safety = safety - 25.0
    }
    if prob.p_trash >= 0.999 {
      safety = safety + 100.0
    }
    safety = safety + my_bel.slots[s].age.to_double() * 0.05
    if safety > best_safe {
      best_safe = safety
      best_disc = s
    }
  }
  if best_disc < 0 {
    best_disc = 0
  }
  Discard(best_disc)
}
