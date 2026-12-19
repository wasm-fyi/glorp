///|
/// Identify a player's chop index: the oldest unclued, unprotected card slot.
pub fn find_chop_slot(pb : PlayerBelief, hand_len : Int) -> Int {
  let mut best_slot = -1
  let mut max_age = -1
  for s = 0; s < hand_len; s = s + 1 {
    let sk = pb.slots[s]
    if !sk.touched && !sk.save_marked && sk.age > max_age {
      max_age = sk.age
      best_slot = s
    }
  }
  if best_slot >= 0 {
    best_slot
  } else if hand_len > 0 {
    0
  } else {
    -1
  }
}

///|
/// Update epistemic beliefs across all players when a clue (color or rank) is given.
/// Includes H-Group chop-save protection and finesse/prompt detection.
pub fn apply_clue_epistemic(
  beliefs : Array[PlayerBelief],
  hands : Array[Array[Int]],
  fireworks : Array[Int],
  discard_counts : Array[Int],
  giver : Int,
  target : Int,
  is_color : Bool,
  value : Int,
) -> Int {
  let pb = beliefs[target]
  let hand = hands[target]
  let chop = find_chop_slot(pb, hand.length())
  let cm = if is_color { color_mask(value) } else { rank_mask(value) }

  let mut newly_touched_count = 0
  let mut chop_touched = false
  let mut focus_slot = -1

  for s = 0; s < hand.length(); s = s + 1 {
    let card = hand[s]
    let matches = if is_color {
      card_color(card) == value
    } else {
      card_rank(card) == value
    }
    let sk = pb.slots[s]
    if matches {
      sk.mask = sk.mask & cm
      if is_color {
        sk.clued_color = value
      } else {
        sk.clued_rank = value
      }
      if !sk.touched {
        newly_touched_count = newly_touched_count + 1
        if s == chop {
          chop_touched = true
          focus_slot = s
        } else if focus_slot < 0 {
          focus_slot = s
        }
      }
      sk.touched = true
    } else {
      sk.mask = sk.mask & cm.lnot()
    }
  }

  // Save vs Play convention inference on the focus card
  if focus_slot >= 0 {
    if chop_touched {
      // Rank-5 on chop or critical card on chop -> save_marked unless clearly playable
      let c = hand[focus_slot]
      let r = card_rank(c)
      let col = card_color(c)
      if r == 4 || (card_multiplicity(r) - discard_counts[c] <= 1 && r != fireworks[col]) {
        pb.slots[focus_slot].save_marked = true
      }
    }

    // Finesse check: if focus card in target's hand is 1-step ahead of current firework
    // and an intermediate player holds the connecting playable card in newest slot!
    let fc = hand[focus_slot]
    let fcol = card_color(fc)
    let frank = card_rank(fc)
    if frank == fireworks[fcol] + 1 {
      let num_p = hands.length()
      let mut p = (giver + 1) % num_p
      while p != target {
        let ph = hands[p]
        let p_bel = beliefs[p]
        // Check newest unclued slot (finesse position)
        let mut finesse_s = -1
        let mut min_age = 1000000
        for s = 0; s < ph.length(); s = s + 1 {
          if !p_bel.slots[s].touched && p_bel.slots[s].age < min_age {
            min_age = p_bel.slots[s].age
            finesse_s = s
          }
        }
        if finesse_s >= 0 && ph[finesse_s] == card_id(fcol, frank - 1) {
          p_bel.slots[finesse_s].finesse_play = true
          return 1 // finesse triggered!
        }
        p = (p + 1) % num_p
      }
    }
  }
  if newly_touched_count > 0 { 0 } else { 0 }
}
