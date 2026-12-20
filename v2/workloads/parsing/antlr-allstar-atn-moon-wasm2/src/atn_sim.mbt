// ALL(*) PredictionContext DAG, ATNConfig, ATNConfigSet, and SLL/LL Closure Simulator

const EMPTY_RETURN_STATE : Int = 2147483647

priv enum PredictionContext {
  Empty
  Singleton(PredictionContext, Int, UInt64) // (parent, return_state, cached_hash)
  ArrayCtx(Array[PredictionContext], Array[Int], UInt64)
}

fn ctx_hash(c : PredictionContext) -> UInt64 {
  match c {
    Empty => 0x9E3779B97F4A7C15UL
    Singleton(_, _, h) => h
    ArrayCtx(_, _, h) => h
  }
}

fn make_singleton(parent : PredictionContext, return_state : Int) -> PredictionContext {
  if return_state == EMPTY_RETURN_STATE {
    match parent {
      Empty => return Empty
      _ => ()
    }
  }
  let mut h = ctx_hash(parent) ^ return_state.to_uint64()
  h = h * 0x100000001B3UL
  Singleton(parent, return_state, h)
}

fn make_array_ctx(parents : Array[PredictionContext], return_states : Array[Int]) -> PredictionContext {
  let mut h = 0xCBF29CE484222325UL
  let n = return_states.length()
  let mut i = 0
  while i < n {
    h = (h ^ ctx_hash(parents[i])) * 0x100000001B3UL
    h = (h ^ return_states[i].to_uint64()) * 0x100000001B3UL
    i = i + 1
  }
  ArrayCtx(parents, return_states, h)
}

fn ctx_eq(a : PredictionContext, b : PredictionContext) -> Bool {
  if ctx_hash(a) != ctx_hash(b) {
    return false
  }
  match (a, b) {
    (Empty, Empty) => true
    (Singleton(pa, ra, _), Singleton(pb, rb, _)) => ra == rb && ctx_eq(pa, pb)
    (ArrayCtx(pas, ras, _), ArrayCtx(pbs, rbs, _)) => {
      if ras.length() != rbs.length() {
        return false
      }
      let mut i = 0
      while i < ras.length() {
        if ras[i] != rbs[i] || !ctx_eq(pas[i], pbs[i]) {
          return false
        }
        i = i + 1
      }
      true
    }
    _ => false
  }
}

fn ctx_is_empty(c : PredictionContext) -> Bool {
  match c {
    Empty => true
    _ => false
  }
}

fn ctx_size(c : PredictionContext) -> Int {
  match c {
    Empty => 0
    Singleton(_, _, _) => 1
    ArrayCtx(_, rs, _) => rs.length()
  }
}

fn ctx_get_parent(c : PredictionContext, i : Int) -> PredictionContext {
  match c {
    Empty => Empty
    Singleton(p, _, _) => p
    ArrayCtx(ps, _, _) => ps[i]
  }
}

fn ctx_get_return_state(c : PredictionContext, i : Int) -> Int {
  match c {
    Empty => EMPTY_RETURN_STATE
    Singleton(_, r, _) => r
    ArrayCtx(_, rs, _) => rs[i]
  }
}

fn ctx_has_empty_path(c : PredictionContext) -> Bool {
  match c {
    Empty => true
    Singleton(_, r, _) => r == EMPTY_RETURN_STATE
    ArrayCtx(_, rs, _) => {
      let n = rs.length()
      n > 0 && rs[n - 1] == EMPTY_RETURN_STATE
    }
  }
}

fn merge_contexts(a : PredictionContext, b : PredictionContext, depth : Int) -> PredictionContext {
  if ctx_eq(a, b) {
    return a
  }
  if depth > 12 {
    return a
  }
  match (a, b) {
    (Empty, _) =>
      match b {
        Empty => Empty
        Singleton(_, r, _) =>
          if r == EMPTY_RETURN_STATE {
            b
          } else {
            make_array_ctx([Empty, b], [EMPTY_RETURN_STATE, r])
          }
        ArrayCtx(ps, rs, _) =>
          if ctx_has_empty_path(b) {
            b
          } else {
            let np = ps.copy()
            let nr = rs.copy()
            np.push(Empty)
            nr.push(EMPTY_RETURN_STATE)
            make_array_ctx(np, nr)
          }
      }
    (_, Empty) => merge_contexts(b, a, depth + 1)
    (Singleton(pa, ra, _), Singleton(pb, rb, _)) =>
      if ra == rb {
        make_singleton(merge_contexts(pa, pb, depth + 1), ra)
      } else if ra < rb {
        make_array_ctx([pa, pb], [ra, rb])
      } else {
        make_array_ctx([pb, pa], [rb, ra])
      }
    _ => {
      // Sorted union merge of return states
      let na = ctx_size(a)
      let nb = ctx_size(b)
      let ps : Array[PredictionContext] = []
      let rs : Array[Int] = []
      let mut ia = 0
      let mut ib = 0
      while ia < na && ib < nb {
        let ra = ctx_get_return_state(a, ia)
        let rb = ctx_get_return_state(b, ib)
        if ra == rb {
          ps.push(merge_contexts(ctx_get_parent(a, ia), ctx_get_parent(b, ib), depth + 1))
          rs.push(ra)
          ia = ia + 1
          ib = ib + 1
        } else if ra < rb {
          ps.push(ctx_get_parent(a, ia))
          rs.push(ra)
          ia = ia + 1
        } else {
          ps.push(ctx_get_parent(b, ib))
          rs.push(rb)
          ib = ib + 1
        }
      }
      while ia < na {
        ps.push(ctx_get_parent(a, ia))
        rs.push(ctx_get_return_state(a, ia))
        ia = ia + 1
      }
      while ib < nb {
        ps.push(ctx_get_parent(b, ib))
        rs.push(ctx_get_return_state(b, ib))
        ib = ib + 1
      }
      if rs.length() == 1 {
        make_singleton(ps[0], rs[0])
      } else {
        make_array_ctx(ps, rs)
      }
    }
  }
}

priv struct ATNConfig {
  state_id : Int
  alt : Int
  mut context : PredictionContext
  reaches_into_outer : Int
  prec_filter : Int
}

fn config_same_key(a : ATNConfig, b : ATNConfig) -> Bool {
  a.state_id == b.state_id && a.alt == b.alt && a.prec_filter == b.prec_filter &&
  ctx_eq(a.context, b.context)
}

priv struct ATNConfigSet {
  full_ctx : Bool
  configs : Array[ATNConfig]
  mut unique_alt : Int
  mut dips_into_outer : Bool
  mut has_conflict : Bool
  mut cached_hash : UInt64
}

fn ATNConfigSet::new(full_ctx : Bool) -> ATNConfigSet {
  {
    full_ctx,
    configs: [],
    unique_alt: 0,
    dips_into_outer: false,
    has_conflict: false,
    cached_hash: 0UL,
  }
}

fn ATNConfigSet::add(self : ATNConfigSet, cfg : ATNConfig, tel : SimTelemetry) -> Bool {
  if cfg.reaches_into_outer > 0 {
    self.dips_into_outer = true
  }
  let mut i = 0
  while i < self.configs.length() {
    let existing = self.configs[i]
    if existing.state_id == cfg.state_id && existing.alt == cfg.alt && existing.prec_filter == cfg.prec_filter {
      if ctx_eq(existing.context, cfg.context) {
        return false
      }
      existing.context = merge_contexts(existing.context, cfg.context, 0)
      tel.ctx_merges = tel.ctx_merges + 1
      return true
    }
    i = i + 1
  }
  self.configs.push(cfg)
  true
}

fn ATNConfigSet::finalize_metrics(self : ATNConfigSet) -> Unit {
  let n = self.configs.length()
  if n == 0 {
    self.unique_alt = 0
    self.has_conflict = false
    self.cached_hash = 0UL
    return
  }
  let first_alt = self.configs[0].alt
  let mut same_alt = true
  let mut h = 0xCBF29CE484222325UL
  let mut i = 0
  while i < n {
    let c = self.configs[i]
    if c.alt != first_alt {
      same_alt = false
    }
    h = (h ^ c.state_id.to_uint64()) * 0x100000001B3UL
    h = (h ^ c.alt.to_uint64()) * 0x100000001B3UL
    h = (h ^ ctx_hash(c.context)) * 0x100000001B3UL
    i = i + 1
  }
  self.unique_alt = if same_alt { first_alt } else { 0 }
  self.has_conflict = !same_alt
  self.cached_hash = h
}

fn config_set_eq(a : ATNConfigSet, b : ATNConfigSet) -> Bool {
  if a.cached_hash != b.cached_hash || a.configs.length() != b.configs.length() {
    return false
  }
  let mut i = 0
  while i < a.configs.length() {
    let ca = a.configs[i]
    let mut found = false
    let mut j = 0
    while j < b.configs.length() {
      if config_same_key(ca, b.configs[j]) {
        found = true
        break
      }
      j = j + 1
    }
    if !found {
      return false
    }
    i = i + 1
  }
  true
}

priv struct SimTelemetry {
  mut closure_steps : Int
  mut reach_calls : Int
  mut ctx_merges : Int
  mut sll_predictions : Int
  mut ll_upgrades : Int
  mut dfa_states_created : Int
  mut dfa_cache_hits : Int
  mut dfa_tail_steps : Int
}

fn closure_step(
  atn : ATN,
  cfg : ATNConfig,
  out_set : ATNConfigSet,
  visited : Array[ATNConfig],
  full_ctx : Bool,
  outer_ctx : PredictionContext,
  depth : Int,
  tel : SimTelemetry
) -> Unit {
  if depth > 48 {
    let _ = out_set.add(cfg, tel)
    return
  }
  // Cycle check
  let mut v = 0
  while v < visited.length() {
    if config_same_key(visited[v], cfg) {
      return
    }
    v = v + 1
  }
  visited.push(cfg)
  tel.closure_steps = tel.closure_steps + 1

  let st = atn.states[cfg.state_id]
  match st.kind {
    RuleStop(_) => {
      if !ctx_is_empty(cfg.context) {
        let n = ctx_size(cfg.context)
        let mut i = 0
        while i < n {
          let ret_st = ctx_get_return_state(cfg.context, i)
          let par = ctx_get_parent(cfg.context, i)
          if ret_st == EMPTY_RETURN_STATE {
            if full_ctx {
              let _ = out_set.add({
                state_id: cfg.state_id,
                alt: cfg.alt,
                context: Empty,
                reaches_into_outer: cfg.reaches_into_outer,
                prec_filter: cfg.prec_filter,
              }, tel)
            }
          } else {
            closure_step(
              atn,
              {
                state_id: ret_st,
                alt: cfg.alt,
                context: par,
                reaches_into_outer: cfg.reaches_into_outer,
                prec_filter: cfg.prec_filter,
              },
              out_set,
              visited,
              full_ctx,
              outer_ctx,
              depth + 1,
              tel,
            )
          }
          i = i + 1
        }
        return
      } else if full_ctx {
        let _ = out_set.add(cfg, tel)
        return
      } else {
        // SLL dips into outer context when hitting RuleStop with empty context
        let _ = out_set.add({
          state_id: cfg.state_id,
          alt: cfg.alt,
          context: cfg.context,
          reaches_into_outer: cfg.reaches_into_outer + 1,
          prec_filter: cfg.prec_filter,
        }, tel)
      }
    }
    _ => ()
  }

  let mut ti = 0
  while ti < st.transitions.length() {
    let tr = st.transitions[ti]
    if trans_is_epsilon(tr) {
      match tr {
        RuleTrans(_, prec, follow_state, target) => {
          let new_ctx = make_singleton(cfg.context, follow_state)
          closure_step(
            atn,
            {
              state_id: target,
              alt: cfg.alt,
              context: new_ctx,
              reaches_into_outer: cfg.reaches_into_outer,
              prec_filter: prec,
            },
            out_set,
            visited,
            full_ctx,
            outer_ctx,
            depth + 1,
            tel,
          )
        }
        PrecedencePred(min_prec, target) =>
          if cfg.prec_filter >= min_prec {
            closure_step(
              atn,
              {
                state_id: target,
                alt: cfg.alt,
                context: cfg.context,
                reaches_into_outer: cfg.reaches_into_outer,
                prec_filter: cfg.prec_filter,
              },
              out_set,
              visited,
              full_ctx,
              outer_ctx,
              depth + 1,
              tel,
            )
          }
        _ => {
          let target = trans_target(tr)
          closure_step(
            atn,
            {
              state_id: target,
              alt: cfg.alt,
              context: cfg.context,
              reaches_into_outer: cfg.reaches_into_outer,
              prec_filter: cfg.prec_filter,
            },
            out_set,
            visited,
            full_ctx,
            outer_ctx,
            depth + 1,
            tel,
          )
        }
      }
    } else {
      // Non-epsilon transition: stop closure and record config in set
      let _ = out_set.add(cfg, tel)
    }
    ti = ti + 1
  }
  if st.transitions.length() == 0 {
    let _ = out_set.add(cfg, tel)
  }
}

fn compute_start_state(
  atn : ATN,
  dec_state_id : Int,
  outer_ctx : PredictionContext,
  full_ctx : Bool,
  tel : SimTelemetry
) -> ATNConfigSet {
  let set = ATNConfigSet::new(full_ctx)
  let dec_st = atn.states[dec_state_id]
  let visited : Array[ATNConfig] = []
  let mut i = 0
  while i < dec_st.transitions.length() {
    let alt = i + 1
    let target = trans_target(dec_st.transitions[i])
    let init_cfg : ATNConfig = {
      state_id: target,
      alt,
      context: if full_ctx { outer_ctx } else { Empty },
      reaches_into_outer: 0,
      prec_filter: 0,
    }
    closure_step(atn, init_cfg, set, visited, full_ctx, outer_ctx, 0, tel)
    i = i + 1
  }
  set.finalize_metrics()
  set
}

fn compute_reach_set(
  atn : ATN,
  closure_set : ATNConfigSet,
  tok_type : Int,
  full_ctx : Bool,
  outer_ctx : PredictionContext,
  tel : SimTelemetry
) -> ATNConfigSet {
  tel.reach_calls = tel.reach_calls + 1
  let next_set = ATNConfigSet::new(full_ctx)
  let visited : Array[ATNConfig] = []
  let mut i = 0
  while i < closure_set.configs.length() {
    let cfg = closure_set.configs[i]
    let st = atn.states[cfg.state_id]
    let mut ti = 0
    while ti < st.transitions.length() {
      let tr = st.transitions[ti]
      if trans_matches(tr, tok_type) {
        let target = trans_target(tr)
        let moved : ATNConfig = {
          state_id: target,
          alt: cfg.alt,
          context: cfg.context,
          reaches_into_outer: cfg.reaches_into_outer,
          prec_filter: cfg.prec_filter,
        }
        closure_step(atn, moved, next_set, visited, full_ctx, outer_ctx, 0, tel)
      }
      ti = ti + 1
    }
    i = i + 1
  }
  next_set.finalize_metrics()
  next_set
}
