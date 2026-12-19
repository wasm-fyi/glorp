priv struct InfoSet {
  regret_sum : Array[Double]
  strategy_sum : Array[Double]
  num_actions : Int
  mut visits : Int
}

fn InfoSet::new(num_actions : Int) -> InfoSet {
  {
    regret_sum: Array::make(num_actions, 0.0),
    strategy_sum: Array::make(num_actions, 0.0),
    num_actions,
    visits: 0,
  }
}

fn get_or_create(
  map : @hashmap.HashMap[String, InfoSet],
  key : String,
  num_actions : Int
) -> InfoSet {
  match map.get(key) {
    Some(info) => info
    None => {
      let info = InfoSet::new(num_actions)
      map.set(key, info)
      info
    }
  }
}

fn regret_matching(info : InfoSet) -> Array[Double] {
  let n = info.num_actions
  let strat = Array::make(n, 0.0)
  let mut pos_sum = 0.0
  for i = 0; i < n; i = i + 1 {
    let r = info.regret_sum[i]
    if r > 0.0 {
      strat[i] = r
      pos_sum += r
    }
  }
  if pos_sum > 0.0 {
    for i = 0; i < n; i = i + 1 {
      strat[i] = strat[i] / pos_sum
    }
  } else {
    let u = 1.0 / n.to_double()
    for i = 0; i < n; i = i + 1 {
      strat[i] = u
    }
  }
  strat
}

fn average_strategy(info : InfoSet) -> Array[Double] {
  let n = info.num_actions
  let avg = Array::make(n, 0.0)
  let mut sum = 0.0
  for i = 0; i < n; i = i + 1 {
    sum += info.strategy_sum[i]
  }
  if sum > 1.0e-12 {
    for i = 0; i < n; i = i + 1 {
      avg[i] = info.strategy_sum[i] / sum
    }
  } else {
    let u = 1.0 / n.to_double()
    for i = 0; i < n; i = i + 1 {
      avg[i] = u
    }
  }
  avg
}

fn next_u64(rng : Ref[UInt64]) -> UInt64 {
  let mut x = rng.val
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  rng.val = x
  x
}

fn next_f64(rng : Ref[UInt64]) -> Double {
  let v = next_u64(rng) >> 11
  v.to_double() / 9007199254740992.0
}

fn sample_action(probs : Array[Double], n : Int, rng : Ref[UInt64]) -> Int {
  let u = next_f64(rng)
  let mut cdf = 0.0
  for i = 0; i < n - 1; i = i + 1 {
    cdf += probs[i]
    if u < cdf {
      return i
    }
  }
  n - 1
}

// ---------- Kuhn Poker ----------
// Cards: 0 = J, 1 = Q, 2 = K
// Actions: 'p' = pass/check/fold, 'b' = bet/call

fn kuhn_terminal_payoff(c0 : Int, c1 : Int, history : String, traverser : Int) -> (Bool, Double) {
  let len = history.length()
  if len < 2 {
    return (false, 0.0)
  }
  let p0_wins = c0 > c1
  let payoff_p0 = match history {
    "pp" => if p0_wins { 1.0 } else { -1.0 }
    "bp" => 1.0
    "bb" => if p0_wins { 2.0 } else { -2.0 }
    "pbp" => -1.0
    "pbb" => if p0_wins { 2.0 } else { -2.0 }
    _ => return (false, 0.0)
  }
  (true, if traverser == 0 { payoff_p0 } else { -payoff_p0 })
}

fn kuhn_key(card : Int, history : String) -> String {
  let sb = StringBuilder::new()
  sb.write_string("K:")
  sb.write_char(if card == 0 { 'J' } else if card == 1 { 'Q' } else { 'K' })
  sb.write_char(':')
  sb.write_string(history)
  sb.to_string()
}

fn kuhn_mccfr(
  infosets : @hashmap.HashMap[String, InfoSet],
  c0 : Int,
  c1 : Int,
  history : String,
  traverser : Int,
  rng : Ref[UInt64],
  iter_weight : Double
) -> Double {
  let (is_term, payoff) = kuhn_terminal_payoff(c0, c1, history, traverser)
  if is_term {
    return payoff
  }
  let player = history.length() % 2
  let card = if player == 0 { c0 } else { c1 }
  let key = kuhn_key(card, history)
  let info = get_or_create(infosets, key, 2)
  let strat = regret_matching(info)
  info.visits += 1

  if player == traverser {
    let util0 = kuhn_mccfr(infosets, c0, c1, history + "p", traverser, rng, iter_weight)
    let util1 = kuhn_mccfr(infosets, c0, c1, history + "b", traverser, rng, iter_weight)
    let node_util = strat[0] * util0 + strat[1] * util1
    info.regret_sum[0] += util0 - node_util
    info.regret_sum[1] += util1 - node_util
    // CFR+ floor at zero accelerates Nash convergence
    if info.regret_sum[0] < 0.0 {
      info.regret_sum[0] = 0.0
    }
    if info.regret_sum[1] < 0.0 {
      info.regret_sum[1] = 0.0
    }
    node_util
  } else {
    // External sampling: sample single opponent action & accumulate opponent average strategy
    info.strategy_sum[0] += iter_weight * strat[0]
    info.strategy_sum[1] += iter_weight * strat[1]
    let a = sample_action(strat, 2, rng)
    let act_ch = if a == 0 { "p" } else { "b" }
    kuhn_mccfr(infosets, c0, c1, history + act_ch, traverser, rng, iter_weight)
  }
}

fn kuhn_eval_ev(
  infosets : @hashmap.HashMap[String, InfoSet],
  c0 : Int,
  c1 : Int,
  history : String
) -> Double {
  let (is_term, payoff) = kuhn_terminal_payoff(c0, c1, history, 0)
  if is_term {
    return payoff
  }
  let player = history.length() % 2
  let card = if player == 0 { c0 } else { c1 }
  let strat = match infosets.get(kuhn_key(card, history)) {
    Some(info) => average_strategy(info)
    None => [0.5, 0.5]
  }
  strat[0] * kuhn_eval_ev(infosets, c0, c1, history + "p") +
  strat[1] * kuhn_eval_ev(infosets, c0, c1, history + "b")
}

// Exact Best Response value for `br_player` against opponent's average strategy
fn kuhn_br_rec(
  infosets : @hashmap.HashMap[String, InfoSet],
  br_player : Int,
  br_card : Int,
  history : String,
  opp_probs : Array[Double]
) -> Double {
  // Check terminal with dummy opp card (payoff summed over opp cards)
  let (term_probe, _) = kuhn_terminal_payoff(0, 1, history, br_player)
  if term_probe {
    let mut sum = 0.0
    for opp = 0; opp < 3; opp = opp + 1 {
      if opp != br_card {
        let c0 = if br_player == 0 { br_card } else { opp }
        let c1 = if br_player == 0 { opp } else { br_card }
        let (_, p) = kuhn_terminal_payoff(c0, c1, history, br_player)
        sum += opp_probs[opp] * p
      }
    }
    return sum
  }
  let player = history.length() % 2
  if player == br_player {
    let v0 = kuhn_br_rec(infosets, br_player, br_card, history + "p", opp_probs)
    let v1 = kuhn_br_rec(infosets, br_player, br_card, history + "b", opp_probs)
    if v0 >= v1 { v0 } else { v1 }
  } else {
    let next_p0 = Array::make(3, 0.0)
    let next_p1 = Array::make(3, 0.0)
    for opp = 0; opp < 3; opp = opp + 1 {
      if opp != br_card && opp_probs[opp] > 0.0 {
        let strat = match infosets.get(kuhn_key(opp, history)) {
          Some(info) => average_strategy(info)
          None => [0.5, 0.5]
        }
        next_p0[opp] = opp_probs[opp] * strat[0]
        next_p1[opp] = opp_probs[opp] * strat[1]
      }
    }
    kuhn_br_rec(infosets, br_player, br_card, history + "p", next_p0) +
    kuhn_br_rec(infosets, br_player, br_card, history + "b", next_p1)
  }
}

fn kuhn_exploitability(infosets : @hashmap.HashMap[String, InfoSet]) -> (Double, Double) {
  let mut ev_p0 = 0.0
  for c0 = 0; c0 < 3; c0 = c0 + 1 {
    for c1 = 0; c1 < 3; c1 = c1 + 1 {
      if c0 != c1 {
        ev_p0 += kuhn_eval_ev(infosets, c0, c1, "") / 6.0
      }
    }
  }
  let mut br0 = 0.0
  let mut br1 = 0.0
  for c = 0; c < 3; c = c + 1 {
    let opp_init = Array::make(3, 0.0)
    for opp = 0; opp < 3; opp = opp + 1 {
      if opp != c {
        opp_init[opp] = 0.5
      }
    }
    br0 += kuhn_br_rec(infosets, 0, c, "", opp_init) / 3.0
    br1 += kuhn_br_rec(infosets, 1, c, "", opp_init) / 3.0
  }
  (ev_p0, 0.5 * (br0 + br1))
}

// ---------- Leduc Hold'em ----------
// 6-card deck: 0,0 (J), 1,1 (Q), 2,2 (K)
// Round 0 (preflop): bet = 2, max 2 bets/raises
// Round 1 (flop): public board card revealed, bet = 4, max 2 bets/raises
// Actions encoded in history: 'c' (check/call), 'r' (bet/raise), 'f' (fold), '/' (round sep)

fn leduc_hand_strength(priv_rank : Int, board_rank : Int) -> Int {
  if priv_rank == board_rank {
    10 + priv_rank // pair beats any high card
  } else {
    priv_rank
  }
}

fn leduc_round_state(
  h : String
) -> (Int, Int, Int, Int, Bool, Int, Int) {
  // Returns: (round, pot_p0, pot_p1, bets_in_round, round_done, folded_player, actor)
  // folded_player: -1 none, 0 or 1 folded
  let mut round = 0
  let mut pot0 = 1
  let mut pot1 = 1
  let mut bets = 0
  let mut actor = 0
  let mut actions_in_round = 0
  let mut round_done = false
  for ch in h {
    if ch == '/' {
      round = 1
      bets = 0
      actor = 0
      actions_in_round = 0
      round_done = false
    } else if ch == 'f' {
      return (round, pot0, pot1, bets, true, actor, actor)
    } else if ch == 'r' {
      let bet_sz = if round == 0 { 2 } else { 4 }
      if actor == 0 {
        pot0 = pot1 + bet_sz
      } else {
        pot1 = pot0 + bet_sz
      }
      bets += 1
      actions_in_round += 1
      actor = 1 - actor
      round_done = false
    } else {
      // 'c' = check or call
      if pot0 != pot1 {
        if actor == 0 {
          pot0 = pot1
        } else {
          pot1 = pot0
        }
        round_done = true
      } else {
        actions_in_round += 1
        if actions_in_round >= 2 {
          round_done = true
        } else {
          actor = 1 - actor
        }
      }
    }
  }
  (round, pot0, pot1, bets, round_done, -1, actor)
}

fn leduc_legal_actions(bets_in_round : Int, facing_bet : Bool) -> Array[Char] {
  if facing_bet {
    if bets_in_round < 2 {
      ['f', 'c', 'r']
    } else {
      ['f', 'c']
    }
  } else if bets_in_round < 2 {
    ['c', 'r']
  } else {
    ['c']
  }
}

fn leduc_key(priv_rank : Int, board_rank : Int, round : Int, history : String) -> String {
  let sb = StringBuilder::new()
  sb.write_string("L:")
  sb.write_char(if priv_rank == 0 { 'J' } else if priv_rank == 1 { 'Q' } else { 'K' })
  sb.write_char(':')
  if round == 0 {
    sb.write_char('_')
  } else {
    sb.write_char(if board_rank == 0 { 'J' } else if board_rank == 1 { 'Q' } else { 'K' })
  }
  sb.write_char(':')
  sb.write_string(history)
  sb.to_string()
}

fn leduc_terminal_payoff(
  c0 : Int,
  c1 : Int,
  board : Int,
  pot0 : Int,
  pot1 : Int,
  folded : Int,
  traverser : Int
) -> Double {
  let p0_val = if folded == 0 {
    -pot0.to_double()
  } else if folded == 1 {
    pot1.to_double()
  } else {
    let s0 = leduc_hand_strength(c0, board)
    let s1 = leduc_hand_strength(c1, board)
    if s0 > s1 {
      pot1.to_double()
    } else if s1 > s0 {
      -pot0.to_double()
    } else {
      0.0
    }
  }
  if traverser == 0 { p0_val } else { -p0_val }
}

fn leduc_mccfr(
  infosets : @hashmap.HashMap[String, InfoSet],
  c0 : Int,
  c1 : Int,
  board : Int,
  history : String,
  traverser : Int,
  rng : Ref[UInt64],
  iter_weight : Double
) -> Double {
  let (round, pot0, pot1, bets, round_done, folded, actor) = leduc_round_state(history)
  if folded != -1 {
    return leduc_terminal_payoff(c0, c1, board, pot0, pot1, folded, traverser)
  }
  if round_done {
    if round == 0 {
      return leduc_mccfr(infosets, c0, c1, board, history + "/", traverser, rng, iter_weight)
    } else {
      return leduc_terminal_payoff(c0, c1, board, pot0, pot1, -1, traverser)
    }
  }

  let facing_bet = pot0 != pot1
  let actions = leduc_legal_actions(bets, facing_bet)
  let na = actions.length()
  let priv_rank = if actor == 0 { c0 } else { c1 }
  let key = leduc_key(priv_rank, board, round, history)
  let info = get_or_create(infosets, key, na)
  let strat = regret_matching(info)
  info.visits += 1

  if actor == traverser {
    let utils = Array::make(na, 0.0)
    let mut node_util = 0.0
    for i = 0; i < na; i = i + 1 {
      let next_h = history + actions[i].to_string()
      utils[i] = leduc_mccfr(infosets, c0, c1, board, next_h, traverser, rng, iter_weight)
      node_util += strat[i] * utils[i]
    }
    for i = 0; i < na; i = i + 1 {
      info.regret_sum[i] += utils[i] - node_util
      if info.regret_sum[i] < 0.0 {
        info.regret_sum[i] = 0.0
      }
    }
    node_util
  } else {
    for i = 0; i < na; i = i + 1 {
      info.strategy_sum[i] += iter_weight * strat[i]
    }
    let a = sample_action(strat, na, rng)
    let next_h = history + actions[a].to_string()
    leduc_mccfr(infosets, c0, c1, board, next_h, traverser, rng, iter_weight)
  }
}

// Sample a random 3-card deal from 6-card deck [0,0,1,1,2,2]
fn sample_leduc_deal(rng : Ref[UInt64]) -> (Int, Int, Int) {
  let deck : Array[Int] = [0, 0, 1, 1, 2, 2]
  for i = 0; i < 3; i = i + 1 {
    let rem = 6 - i
    let j = i + (next_u64(rng) % rem.to_uint64()).to_int()
    let tmp = deck[i]
    deck[i] = deck[j]
    deck[j] = tmp
  }
  (deck[0], deck[1], deck[2])
}

fn leduc_deal_prob(c0 : Int, c1 : Int, board : Int) -> Double {
  let counts = [2, 2, 2]
  let p0 = counts[c0].to_double() / 6.0
  counts[c0] -= 1
  let p1 = counts[c1].to_double() / 5.0
  counts[c1] -= 1
  let pb = counts[board].to_double() / 4.0
  p0 * p1 * pb
}

fn leduc_eval_deal_ev(
  infosets : @hashmap.HashMap[String, InfoSet],
  c0 : Int,
  c1 : Int,
  board : Int,
  history : String
) -> Double {
  let (round, pot0, pot1, bets, round_done, folded, actor) = leduc_round_state(history)
  if folded != -1 {
    return leduc_terminal_payoff(c0, c1, board, pot0, pot1, folded, 0)
  }
  if round_done {
    if round == 0 {
      return leduc_eval_deal_ev(infosets, c0, c1, board, history + "/")
    } else {
      return leduc_terminal_payoff(c0, c1, board, pot0, pot1, -1, 0)
    }
  }
  let facing_bet = pot0 != pot1
  let actions = leduc_legal_actions(bets, facing_bet)
  let na = actions.length()
  let priv_rank = if actor == 0 { c0 } else { c1 }
  let strat = match infosets.get(leduc_key(priv_rank, board, round, history)) {
    Some(info) => average_strategy(info)
    None => Array::make(na, 1.0 / na.to_double())
  }
  let mut ev = 0.0
  for i = 0; i < na; i = i + 1 {
    ev += strat[i] * leduc_eval_deal_ev(infosets, c0, c1, board, history + actions[i].to_string())
  }
  ev
}

fn leduc_expected_ev(infosets : @hashmap.HashMap[String, InfoSet]) -> Double {
  let mut total = 0.0
  for c0 = 0; c0 < 3; c0 = c0 + 1 {
    for c1 = 0; c1 < 3; c1 = c1 + 1 {
      for b = 0; b < 3; b = b + 1 {
        let p = leduc_deal_prob(c0, c1, b)
        if p > 0.0 {
          total += p * leduc_eval_deal_ev(infosets, c0, c1, b, "")
        }
      }
    }
  }
  total
}
