///|
pub struct SlotKnowledge {
  mut mask : UInt
  mut clued_color : Int  // -1 if unknown
  mut clued_rank : Int   // -1 if unknown
  mut touched : Bool
  mut finesse_play : Bool
  mut save_marked : Bool
  mut age : Int          // turns held
}

///|
pub fn SlotKnowledge::fresh(age : Int) -> SlotKnowledge {
  {
    mask: ALL_CARDS_MASK,
    clued_color: -1,
    clued_rank: -1,
    touched: false,
    finesse_play: false,
    save_marked: false,
    age,
  }
}

///|
pub struct PlayerBelief {
  slots : Array[SlotKnowledge]
}

///|
pub fn PlayerBelief::new(hand_size : Int) -> PlayerBelief {
  let slots : Array[SlotKnowledge] = []
  for i = 0; i < hand_size; i = i + 1 {
    slots.push(SlotKnowledge::fresh(0))
  }
  { slots }
}

///|
/// Count remaining unseen copies of each of the 25 card types from observer `viewer`'s perspective
/// (or public-only perspective when `viewer < 0`).
pub fn compute_unseen_counts(
  fireworks : Array[Int],
  discard_counts : Array[Int],
  hands : Array[Array[Int]],
  viewer : Int,
) -> Array[Int] {
  let rem = Array::make(NUM_CARD_TYPES, 0)
  for c = 0; c < NUM_COLORS; c = c + 1 {
    for r = 0; r < NUM_RANKS; r = r + 1 {
      let id = card_id(c, r)
      let mut cnt = card_multiplicity(r)
      if r < fireworks[c] {
        cnt = cnt - 1
      }
      cnt = cnt - discard_counts[id]
      rem[id] = cnt
    }
  }
  for p = 0; p < hands.length(); p = p + 1 {
    if p == viewer {
      continue
    }
    let h = hands[p]
    for s = 0; s < h.length(); s = s + 1 {
      let id = h[s]
      if id >= 0 {
        rem[id] = rem[id] - 1
      }
    }
  }
  for id = 0; id < NUM_CARD_TYPES; id = id + 1 {
    if rem[id] < 0 {
      rem[id] = 0
    }
  }
  rem
}

///|
/// Refine a player's slot masks via card-counting & singleton constraint propagation.
pub fn refine_masks(
  pb : PlayerBelief,
  unseen : Array[Int],
) -> Array[UInt] {
  let n = pb.slots.length()
  let eff : Array[UInt] = Array::make(n, 0U)
  let mut zero_mask = 0U
  for id = 0; id < NUM_CARD_TYPES; id = id + 1 {
    if unseen[id] <= 0 {
      zero_mask = zero_mask | (1U << id)
    }
  }
  for i = 0; i < n; i = i + 1 {
    eff[i] = pb.slots[i].mask & zero_mask.lnot()
  }

  // Fixed-point singleton elimination for unique remaining copies (e.g. 5s or last copy)
  let rem_copy = unseen.copy()
  let resolved = Array::make(n, false)
  let mut changed = true
  while changed {
    changed = false
    for i = 0; i < n; i = i + 1 {
      if resolved[i] {
        continue
      }
      let m = eff[i]
      if m != 0U && (m & (m - 1U)) == 0U {
        // Singleton bit
        let mut bit_id = 0
        let mut tmp = m
        while (tmp & 1U) == 0U {
          tmp = tmp >> 1
          bit_id = bit_id + 1
        }
        resolved[i] = true
        if rem_copy[bit_id] > 0 {
          rem_copy[bit_id] = rem_copy[bit_id] - 1
          if rem_copy[bit_id] == 0 {
            let clear = (1U << bit_id).lnot()
            for j = 0; j < n; j = j + 1 {
              if j != i && (eff[j] & (1U << bit_id)) != 0U {
                eff[j] = eff[j] & clear
                changed = true
              }
            }
          }
        }
      }
    }
  }
  eff
}

///|
pub struct SlotProb {
  p_play : Double
  p_trash : Double
  p_critical : Double
  possible_count : Int
}

///|
/// Evaluate exact Bayesian posterior probabilities for a slot given effective mask & unseen deck counts.
pub fn evaluate_slot_prob(
  eff_mask : UInt,
  fireworks : Array[Int],
  discard_counts : Array[Int],
  unseen : Array[Int],
) -> SlotProb {
  let mut total_w = 0
  let mut play_w = 0
  let mut trash_w = 0
  let mut crit_w = 0
  let mut bits = 0

  for id = 0; id < NUM_CARD_TYPES; id = id + 1 {
    if (eff_mask & (1U << id)) == 0U {
      continue
    }
    let w = unseen[id]
    if w <= 0 {
      continue
    }
    bits = bits + 1
    total_w = total_w + w
    let c = card_color(id)
    let r = card_rank(id)
    let fw = fireworks[c]
    if r == fw {
      play_w = play_w + w
    }
    if r < fw || is_color_dead(c, r, fw, discard_counts) {
      trash_w = trash_w + w
    } else if card_multiplicity(r) - discard_counts[id] <= 1 {
      crit_w = crit_w + w
    }
  }

  if total_w <= 0 {
    { p_play: 0.0, p_trash: 0.0, p_critical: 0.0, possible_count: bits }
  } else {
    let tw = total_w.to_double()
    {
      p_play: play_w.to_double() / tw,
      p_trash: trash_w.to_double() / tw,
      p_critical: crit_w.to_double() / tw,
      possible_count: bits,
    }
  }
}

///|
pub fn is_color_dead(
  color : Int,
  rank_idx : Int,
  fw_level : Int,
  discard_counts : Array[Int],
) -> Bool {
  if rank_idx < fw_level {
    return true
  }
  for r = fw_level; r < rank_idx; r = r + 1 {
    let id = card_id(color, r)
    if discard_counts[id] >= card_multiplicity(r) {
      return true
    }
  }
  false
}
