// Prediction DFA Cache + Adaptive SLL -> LL(*) Prediction Engine

priv struct DFAState {
  state_number : Int
  configs : ATNConfigSet
  edges : Array[DFAState?]       // indexed by token kind [0..TOK_NUM_TYPES-1]
  mut is_accept : Bool
  mut prediction : Int
  mut requires_full_ctx : Bool
}

fn DFAState::new(state_number : Int, configs : ATNConfigSet) -> DFAState {
  let edges : Array[DFAState?] = Array::make(TOK_NUM_TYPES, None)
  let is_accept = configs.unique_alt != 0 && configs.configs.length() > 0
  let prediction = configs.unique_alt
  {
    state_number,
    configs,
    edges,
    is_accept,
    prediction,
    requires_full_ctx: false,
  }
}

priv struct DecisionDFA {
  decision_id : Int
  atn_start_state : Int
  states : Array[DFAState]
  mut s0 : DFAState?
  mut s0_full : DFAState?
}

fn DecisionDFA::new(decision_id : Int, atn_start_state : Int) -> DecisionDFA {
  { decision_id, atn_start_state, states: [], s0: None, s0_full: None }
}

fn DecisionDFA::find_or_add_state(self : DecisionDFA, cfg_set : ATNConfigSet, tel : SimTelemetry) -> DFAState {
  let mut i = 0
  while i < self.states.length() {
    if config_set_eq(self.states[i].configs, cfg_set) {
      return self.states[i]
    }
    i = i + 1
  }
  let st = DFAState::new(self.states.length(), cfg_set)
  self.states.push(st)
  tel.dfa_states_created = tel.dfa_states_created + 1
  st
}

// Check if all surviving configs in conflict agree on lowest alt on EOF or unambiguous winner
fn resolve_conflicting_alt(configs : ATNConfigSet) -> Int {
  if configs.configs.length() == 0 {
    return 0
  }
  if configs.unique_alt != 0 {
    return configs.unique_alt
  }
  // ANTLR4 resolves true ambiguity in favor of minimum alternative number
  let mut min_alt = configs.configs[0].alt
  let mut i = 1
  while i < configs.configs.length() {
    if configs.configs[i].alt < min_alt {
      min_alt = configs.configs[i].alt
    }
    i = i + 1
  }
  min_alt
}

// Tail-recursive DFA execution step (with SLL -> LL fallback on conflict)
fn exec_dfa_step(
  atn : ATN,
  dfa : DecisionDFA,
  cur : DFAState,
  tokens : Array[Token],
  pos : Int,
  full_ctx : Bool,
  outer_ctx : PredictionContext,
  tel : SimTelemetry
) -> Int {
  tel.dfa_tail_steps = tel.dfa_tail_steps + 1

  if cur.is_accept {
    if cur.requires_full_ctx && !full_ctx {
      return -1 // signal upgrade to LL(*) full-context
    }
    return cur.prediction
  }

  let tok_kind = if pos < tokens.length() { tokens[pos].kind } else { TOK_EOF }
  let safe_tok = if tok_kind >= 0 && tok_kind < TOK_NUM_TYPES { tok_kind } else { 0 }

  let next_state = match cur.edges[safe_tok] {
    Some(cached) => {
      tel.dfa_cache_hits = tel.dfa_cache_hits + 1
      cached
    }
    None => {
      let next_cfgs = compute_reach_set(atn, cur.configs, safe_tok, full_ctx, outer_ctx, tel)
      if next_cfgs.configs.length() == 0 {
        // Dead edge: resolve using current config set minimum alt
        return resolve_conflicting_alt(cur.configs)
      }
      let target = dfa.find_or_add_state(next_cfgs, tel)
      if next_cfgs.has_conflict && !full_ctx && next_cfgs.dips_into_outer {
        // SLL dipped into outer context with conflict -> must verify via LL(*)
        target.requires_full_ctx = true
        target.is_accept = true
      } else if next_cfgs.unique_alt != 0 {
        target.is_accept = true
        target.prediction = next_cfgs.unique_alt
      } else if safe_tok == TOK_EOF {
        target.is_accept = true
        target.prediction = resolve_conflicting_alt(next_cfgs)
      }
      cur.edges[safe_tok] = Some(target)
      target
    }
  }

  if next_state.is_accept {
    if next_state.requires_full_ctx && !full_ctx {
      return -1
    }
    return next_state.prediction
  }
  if safe_tok == TOK_EOF {
    return resolve_conflicting_alt(next_state.configs)
  }

  exec_dfa_step(atn, dfa, next_state, tokens, pos + 1, full_ctx, outer_ctx, tel)
}

fn adaptive_predict(
  atn : ATN,
  dfas : Array[DecisionDFA],
  dec_id : Int,
  tokens : Array[Token],
  pos : Int,
  outer_ctx : PredictionContext,
  tel : SimTelemetry
) -> Int {
  let dfa = dfas[dec_id]
  let s0 = match dfa.s0 {
    Some(st) => st
    None => {
      let start_cfgs = compute_start_state(atn, dfa.atn_start_state, Empty, false, tel)
      let st = dfa.find_or_add_state(start_cfgs, tel)
      dfa.s0 = Some(st)
      st
    }
  }

  let sll_res = exec_dfa_step(atn, dfa, s0, tokens, pos, false, Empty, tel)
  if sll_res > 0 {
    tel.sll_predictions = tel.sll_predictions + 1
    return sll_res
  }

  // Upgrade to full-context LL(*) prediction!
  tel.ll_upgrades = tel.ll_upgrades + 1
  let s0_full = match dfa.s0_full {
    Some(st) => st
    None => {
      let start_cfgs = compute_start_state(atn, dfa.atn_start_state, outer_ctx, true, tel)
      let st = dfa.find_or_add_state(start_cfgs, tel)
      dfa.s0_full = Some(st)
      st
    }
  }
  let ll_res = exec_dfa_step(atn, dfa, s0_full, tokens, pos, true, outer_ctx, tel)
  if ll_res > 0 { ll_res } else { 1 }
}
