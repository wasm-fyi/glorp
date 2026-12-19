///|
pub struct Choice {
  id : Int
  guard_expr : Expr
  target_knot : String
  salience_bias : Int
  once_only : Bool
  effects : Array[Effect]
}

///|
pub enum FlowAction {
  OfferChoices(Array[Choice])
  Divert(String)
  TunnelCall(String, String) // (callee_knot, return_knot)
  TunnelReturn
  EndStory
}

///|
pub struct InkKnot {
  name : String
  line_id : Int
  effects : Array[Effect]
  flow : FlowAction
}

///|
pub struct SalienceRule {
  rule_id : Int
  concept : String
  criteria : Array[Expr]
  priority : Int
  once : Bool
  cooldown : Int
  effects : Array[Effect]
}

///|
pub struct NarrativeVm {
  knots : @hashmap.HashMap[String, InkKnot]
  rules : Array[SalienceRule]
  rule_last_turn : Array[Int]
  rule_fired_cnt : Array[Int]
  tunnel_stack : Array[String]
  used_choices : @hashmap.HashMap[Int, Bool]
}

///|
pub fn NarrativeVm::new(
  knots : Array[InkKnot],
  rules : Array[SalienceRule],
) -> NarrativeVm {
  let map : @hashmap.HashMap[String, InkKnot] = @hashmap.HashMap::from_array(
    [],
    capacity=knots.length() * 2,
  )
  for i = 0; i < knots.length(); i = i + 1 {
    map.set(knots[i].name, knots[i])
  }
  let nr = rules.length()
  {
    knots: map,
    rules,
    rule_last_turn: Array::make(nr, -1000),
    rule_fired_cnt: Array::make(nr, 0),
    tunnel_stack: [],
    used_choices: @hashmap.HashMap::from_array([], capacity=64),
  }
}

///|
pub fn NarrativeVm::query_salience(
  self : NarrativeVm,
  concept : String,
  ws : WorldState,
) -> (Int, Int) {
  let mut best_idx = -1
  let mut best_score = -1000000
  for i = 0; i < self.rules.length(); i = i + 1 {
    let r = self.rules[i]
    if r.concept != concept {
      continue
    }
    if r.once && self.rule_fired_cnt[i] > 0 {
      continue
    }
    if ws.turn - self.rule_last_turn[i] < r.cooldown {
      continue
    }
    let mut matched = true
    for j = 0; j < r.criteria.length(); j = j + 1 {
      if !eval_bool(r.criteria[j], ws) {
        matched = false
        break
      }
    }
    if matched {
      let score = r.criteria.length() * 100 + r.priority - self.rule_fired_cnt[i] * 15
      if score > best_score {
        best_score = score
        best_idx = i
      }
    }
  }
  if best_idx >= 0 {
    let r = self.rules[best_idx]
    self.rule_last_turn[best_idx] = ws.turn
    self.rule_fired_cnt[best_idx] = self.rule_fired_cnt[best_idx] + 1
    for j = 0; j < r.effects.length(); j = j + 1 {
      apply_effect(r.effects[j], ws)
    }
    (r.rule_id, best_score)
  } else {
    (-1, 0)
  }
}

///|
pub fn NarrativeVm::run_dialogue(
  self : NarrativeVm,
  start_knot : String,
  ws : WorldState,
  persona_bias : Int,
  max_steps : Int,
) -> UInt64 {
  let mut cur = start_knot
  let mut h = 14695981039346656037UL

  for step = 0; step < max_steps; step = step + 1 {
    ws.turn = ws.turn + 1
    match self.knots.get(cur) {
      None => break
      Some(knot) => {
        let vc = ws.inc_visit(knot.name)
        for i = 0; i < knot.effects.length(); i = i + 1 {
          apply_effect(knot.effects[i], ws)
        }
        h = (h ^ knot.line_id.to_uint64()) * 1099511628211UL
        h = (h ^ vc.to_uint64()) * 1099511628211UL

        // Query contextual salience bark on each narrative beat
        let (rid, rscore) = self.query_salience("beat_reaction", ws)
        h = (h ^ rid.to_int64().reinterpret_as_uint64()) * 1099511628211UL
        h = (h ^ rscore.to_int64().reinterpret_as_uint64()) * 1099511628211UL

        match knot.flow {
          EndStory => break
          Divert(next) => cur = next
          TunnelCall(callee, ret_knot) => {
            self.tunnel_stack.push(ret_knot)
            cur = callee
          }
          TunnelReturn =>
            match self.tunnel_stack.pop() {
              Some(ret_k) => cur = ret_k
              None => break
            }
          OfferChoices(choices) => {
            let mut best_c : Choice? = None
            let mut best_sal = -1000000
            for i = 0; i < choices.length(); i = i + 1 {
              let ch = choices[i]
              if ch.once_only && self.used_choices.get_or_default(ch.id, false) {
                continue
              }
              if eval_bool(ch.guard_expr, ws) {
                let score = ch.salience_bias +
                  ((ch.id + persona_bias + step) % 5) * 7
                if score > best_sal {
                  best_sal = score
                  best_c = Some(ch)
                }
              }
            }
            match best_c {
              None => break
              Some(ch) => {
                if ch.once_only {
                  self.used_choices.set(ch.id, true)
                }
                for j = 0; j < ch.effects.length(); j = j + 1 {
                  apply_effect(ch.effects[j], ws)
                }
                ws.history.push_back(ch.id)
                h = (h ^ ch.id.to_uint64()) * 1099511628211UL
                cur = ch.target_knot
              }
            }
          }
        }
      }
    }
  }
  h
}
