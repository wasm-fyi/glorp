// WasmGC Augmented Transition Network (ATN) state graph & transition representations

priv enum ATNStateKind {
  Basic
  RuleStart(Int, Int)          // (rule_idx, stop_state)
  RuleStop(Int)                // (rule_idx)
  DecisionStart(Int, Bool)     // (decision_id, non_greedy)
  BlockEnd
  LoopEnd(Int)                 // (loop_back_state)
}

priv enum Transition {
  Epsilon(Int)                 // target state
  Atom(Int, Int)               // (tok_type, target)
  Set(UInt64, Int)             // (64-bit token bitmask, target)
  RuleTrans(Int, Int, Int, Int)// (rule_idx, precedence, follow_state, target)
  Pred(Int, Int, Int)          // (rule_idx, pred_idx, target)
  PrecedencePred(Int, Int)     // (min_prec, target)
}

priv struct ATNState {
  id : Int
  rule_idx : Int
  kind : ATNStateKind
  transitions : Array[Transition]
}

priv struct ATN {
  states : Array[ATNState]
  rule_to_start : Array[Int]
  rule_to_stop : Array[Int]
  decision_to_state : Array[Int]
}

fn ATN::new() -> ATN {
  { states: [], rule_to_start: [], rule_to_stop: [], decision_to_state: [] }
}

fn ATN::add_state(self : ATN, rule_idx : Int, kind : ATNStateKind) -> Int {
  let id = self.states.length()
  self.states.push({ id, rule_idx, kind, transitions: [] })
  id
}

fn ATN::add_rule(self : ATN) -> (Int, Int, Int) {
  let r = self.rule_to_start.length()
  let start_id = self.states.length()
  let stop_id = start_id + 1
  self.states.push({ id: start_id, rule_idx: r, kind: RuleStart(r, stop_id), transitions: [] })
  self.states.push({ id: stop_id, rule_idx: r, kind: RuleStop(r), transitions: [] })
  self.rule_to_start.push(start_id)
  self.rule_to_stop.push(stop_id)
  (r, start_id, stop_id)
}

fn ATN::add_decision(self : ATN, rule_idx : Int, non_greedy : Bool) -> (Int, Int) {
  let dec_id = self.decision_to_state.length()
  let state_id = self.add_state(rule_idx, DecisionStart(dec_id, non_greedy))
  self.decision_to_state.push(state_id)
  (dec_id, state_id)
}

fn ATN::add_trans(self : ATN, from_state : Int, tr : Transition) -> Unit {
  self.states[from_state].transitions.push(tr)
}

fn tok_mask(tok : Int) -> UInt64 {
  if tok >= 0 && tok < 64 {
    1UL << tok
  } else {
    0UL
  }
}

fn trans_matches(tr : Transition, tok : Int) -> Bool {
  match tr {
    Atom(expected, _) => expected == tok
    Set(mask, _) => (mask & tok_mask(tok)) != 0UL
    _ => false
  }
}

fn trans_target(tr : Transition) -> Int {
  match tr {
    Epsilon(t) => t
    Atom(_, t) => t
    Set(_, t) => t
    RuleTrans(_, _, _, t) => t
    Pred(_, _, t) => t
    PrecedencePred(_, t) => t
  }
}

fn trans_is_epsilon(tr : Transition) -> Bool {
  match tr {
    Epsilon(_) => true
    RuleTrans(_, _, _, _) => true
    Pred(_, _, _) => true
    PrecedencePred(_, _) => true
    _ => false
  }
}
