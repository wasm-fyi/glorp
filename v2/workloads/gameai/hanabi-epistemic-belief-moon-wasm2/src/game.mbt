///|
pub struct GameResult {
  score : Int
  fuses_left : Int
  plays : Int
  clues_given : Int
  finesses : Int
  turns : Int
  log_hash : UInt64
}

///|
pub fn simulate_hanabi_game(num_players : Int, seed : UInt64) -> GameResult {
  let hand_size = if num_players <= 3 { 5 } else { 4 }
  let deck_arr = build_shuffled_deck(seed)
  let deck : @deque.Deque[Int] = @deque.Deque::from_array(
    deck_arr,
    capacity=50,
  )

  let hands : Array[Array[Int]] = []
  let beliefs : Array[PlayerBelief] = []
  for _p = 0; _p < num_players; _p = _p + 1 {
    let h : Array[Int] = []
    for _s = 0; _s < hand_size; _s = _s + 1 {
      match deck.pop_front() {
        Some(c) => h.push(c)
        None => ()
      }
    }
    hands.push(h)
    beliefs.push(PlayerBelief::new(h.length()))
  }

  let fireworks = Array::make(NUM_COLORS, 0)
  let discard_counts = Array::make(NUM_CARD_TYPES, 0)
  let mut clues = 8
  let mut fuses = 3
  let mut endgame_turns = -1
  let mut turn = 0
  let mut plays = 0
  let mut clues_given = 0
  let mut finesses = 0
  let mut log_h = 14695981039346656037UL

  let mut cur_player = 0
  while fuses > 0 && endgame_turns != 0 && turn < 120 {
    let score_now = fireworks[0] +
      fireworks[1] +
      fireworks[2] +
      fireworks[3] +
      fireworks[4]
    if score_now == 25 {
      break
    }

    // Age all cards in hands
    for p = 0; p < num_players; p = p + 1 {
      for s = 0; s < beliefs[p].slots.length(); s = s + 1 {
        beliefs[p].slots[s].age = beliefs[p].slots[s].age + 1
      }
    }

    let mv = choose_action(
      cur_player,
      hands,
      beliefs,
      fireworks,
      discard_counts,
      clues,
      fuses,
      deck.length(),
    )

    match mv {
      Play(slot) => {
        let card = hands[cur_player].remove(slot)
        let _ = beliefs[cur_player].slots.remove(slot)
        let col = card_color(card)
        let r = card_rank(card)
        if r == fireworks[col] {
          fireworks[col] = fireworks[col] + 1
          plays = plays + 1
          if r == 4 && clues < 8 {
            clues = clues + 1
          }
        } else {
          fuses = fuses - 1
          discard_counts[card] = discard_counts[card] + 1
        }
        if deck.pop_front() is Some(nc) {
          hands[cur_player].push(nc)
          beliefs[cur_player].slots.push(SlotKnowledge::fresh(0))
        }
        log_h = (log_h ^ (1000 + card * 10 + slot).to_uint64()) * 1099511628211UL
      }
      Discard(slot) => {
        let card = hands[cur_player].remove(slot)
        let _ = beliefs[cur_player].slots.remove(slot)
        discard_counts[card] = discard_counts[card] + 1
        if clues < 8 {
          clues = clues + 1
        }
        if deck.pop_front() is Some(nc) {
          hands[cur_player].push(nc)
          beliefs[cur_player].slots.push(SlotKnowledge::fresh(0))
        }
        log_h = (log_h ^ (2000 + card * 10 + slot).to_uint64()) * 1099511628211UL
      }
      Clue(tgt, is_color, val) => {
        clues = clues - 1
        clues_given = clues_given + 1
        let f_trig = apply_clue_epistemic(
          beliefs, hands, fireworks, discard_counts, cur_player, tgt, is_color, val,
        )
        finesses = finesses + f_trig
        let code = 3000 + tgt * 100 + (if is_color { 50 } else { 0 }) + val
        log_h = (log_h ^ code.to_uint64()) * 1099511628211UL
      }
    }

    if deck.is_empty() && endgame_turns < 0 {
      endgame_turns = num_players
    } else if endgame_turns > 0 {
      endgame_turns = endgame_turns - 1
    }

    cur_player = (cur_player + 1) % num_players
    turn = turn + 1
  }

  let final_score = fireworks[0] +
    fireworks[1] +
    fireworks[2] +
    fireworks[3] +
    fireworks[4]
  {
    score: final_score,
    fuses_left: fuses,
    plays,
    clues_given,
    finesses,
    turns: turn,
    log_hash: log_h,
  }
}
