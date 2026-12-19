// ============================================================================
// Semi-Naive Bottom-Up Stratified Datalog Fixpoint Engine
// ============================================================================

///|
pub struct EvalStats {
  rounds : Int
  rules_fired : Int
  total_tuples : Int
  join_cost_sum : Int
}

///|
fn eval_term(term : Term, env : Array[Int], bound : Array[Bool]) -> Int? {
  match term {
    Const(c) => Some(c)
    Var(v) => if v < env.length() && bound[v] { Some(env[v]) } else { None }
  }
}

///|
fn check_filters(
  rule : Rule,
  env : Array[Int],
  bound : Array[Bool],
) -> Bool {
  for fi = 0; fi < rule.filters.length(); fi = fi + 1 {
    let f = rule.filters[fi]
    match (eval_term(f.lhs, env, bound), eval_term(f.rhs, env, bound)) {
      (Some(a), Some(b)) => {
        let ok = match f.op {
          Eq => a == b
          Neq => a != b
          Lt => a < b
          Le => a <= b
        }
        if !ok {
          return false
        }
      }
      _ => ()
    }
  }
  true
}

///|
fn check_negated(
  rule : Rule,
  neg_lits : Array[Int],
  relations : Array[Relation],
  env : Array[Int],
  bound : Array[Bool],
) -> Bool {
  for ni = 0; ni < neg_lits.length(); ni = ni + 1 {
    let lit = rule.body[neg_lits[ni]]
    let tup : Array[Int] = []
    let mut all_bound = true
    for c = 0; c < lit.atom.args.length(); c = c + 1 {
      match eval_term(lit.atom.args[c], env, bound) {
        Some(v) => tup.push(v)
        None => {
          all_bound = false
          break
        }
      }
    }
    if all_bound && relations[lit.atom.pred].total.contains(tup) {
      return false
    }
  }
  true
}

///|
fn max_var_in_rule(rule : Rule) -> Int {
  let mut mv = -1
  let scan_atom = fn(a : Atom) -> Unit {
    for i = 0; i < a.args.length(); i = i + 1 {
      match a.args[i] {
        Var(v) => if v > mv { mv = v }
        Const(_) => ()
      }
    }
  }
  scan_atom(rule.head)
  for bi = 0; bi < rule.body.length(); bi = bi + 1 {
    scan_atom(rule.body[bi].atom)
  }
  mv + 1
}

///|
fn execute_join_plan(
  rule : Rule,
  plan : JoinPlan,
  relations : Array[Relation],
) -> Int {
  let nvars = max_var_in_rule(rule)
  let env = Array::make(if nvars > 0 { nvars } else { 1 }, 0)
  let bound = Array::make(if nvars > 0 { nvars } else { 1 }, false)
  let head_rel = relations[rule.head.pred]
  let mut derived = 0

  fn recurse(step_idx : Int) -> Unit {
    if step_idx == plan.steps.length() {
      if !check_filters(rule, env, bound) {
        return
      }
      if !check_negated(rule, plan.neg_lits, relations, env, bound) {
        return
      }
      let head_tup : Array[Int] = []
      for c = 0; c < rule.head.args.length(); c = c + 1 {
        match rule.head.args[c] {
          Const(v) => head_tup.push(v)
          Var(v) => head_tup.push(env[v])
        }
      }
      if head_rel.stage_derived(head_tup) {
        derived = derived + 1
      }
      return
    }

    let step = plan.steps[step_idx]
    let atom = rule.body[step.lit_idx].atom
    let rel = relations[atom.pred]
    let store = if step.use_delta { rel.delta } else { rel.total }
    if store.len() == 0 {
      return
    }

    // Select candidate row IDs using planned index probe
    let use_all = step.probe_col == -2
    let cand_ids : Array[Int] = if use_all {
      []
    } else if step.probe_col == -1 {
      let v0 = eval_term(atom.args[0], env, bound).unwrap()
      let v1 = eval_term(atom.args[1], env, bound).unwrap()
      store.lookup_pair01(v0, v1)
    } else {
      let vc = eval_term(atom.args[step.probe_col], env, bound).unwrap()
      store.lookup_col(step.probe_col, vc)
    }

    let count = if use_all { store.len() } else { cand_ids.length() }
    for idx = 0; idx < count; idx = idx + 1 {
      let rid = if use_all { idx } else { cand_ids[idx] }
      let row = store.rows[rid]
      let newly_bound : Array[Int] = []
      let mut ok = true

      for c = 0; c < atom.args.length(); c = c + 1 {
        let val = row[c]
        match atom.args[c] {
          Const(expected) =>
            if val != expected {
              ok = false
              break
            }
          Var(v) =>
            if bound[v] {
              if env[v] != val {
                ok = false
                break
              }
            } else {
              bound[v] = true
              env[v] = val
              newly_bound.push(v)
            }
        }
      }

      if ok {
        recurse(step_idx + 1)
      }

      for bi = 0; bi < newly_bound.length(); bi = bi + 1 {
        bound[newly_bound[bi]] = false
      }
    }
  }

  recurse(0)
  derived
}

///|
/// Evaluate a stratified Datalog program using semi-naive delta-relation
/// fixpoint iteration per stratum.
pub fn evaluate_program(
  prog : Program,
) -> (Array[Relation], EvalStats) raise DatalogError {
  prog.stratify()
  let relations : Array[Relation] = []
  for i = 0; i < prog.preds.length(); i = i + 1 {
    relations.push(Relation::new(prog.preds[i].arity))
  }
  for fi = 0; fi < prog.facts.length(); fi = fi + 1 {
    let (pred, tup) = prog.facts[fi]
    relations[pred].seed_fact(tup)
  }

  let mut total_rounds = 0
  let mut rules_fired = 0
  let mut join_cost_sum = 0

  for stratum = 0; stratum <= prog.max_stratum; stratum = stratum + 1 {
    let nonrec_rules : Array[Rule] = []
    let rec_rules : Array[Rule] = []
    let stratum_preds : Array[Int] = []

    for pi = 0; pi < prog.preds.length(); pi = pi + 1 {
      if prog.preds[pi].stratum == stratum {
        stratum_preds.push(pi)
      }
    }
    for ri = 0; ri < prog.rules.length(); ri = ri + 1 {
      let r = prog.rules[ri]
      if r.stratum == stratum {
        if r.recursive {
          rec_rules.push(r)
        } else {
          nonrec_rules.push(r)
        }
      }
    }

    // 1. Fire non-recursive rules in this stratum once
    for ri = 0; ri < nonrec_rules.length(); ri = ri + 1 {
      let r = nonrec_rules[ri]
      let plan = plan_rule_join(r, relations, -1)
      join_cost_sum = join_cost_sum + plan.estimated_cost
      let _ = execute_join_plan(r, plan, relations)
      rules_fired = rules_fired + 1
    }

    // Promote newly derived non-recursive facts into delta for recursive rules
    for si = 0; si < stratum_preds.length(); si = si + 1 {
      let rel = relations[stratum_preds[si]]
      let n_new = rel.next_delta.len()
      for k = 0; k < n_new; k = k + 1 {
        let tup = rel.next_delta.rows[k]
        if rel.total.insert(tup) {
          let _ = rel.delta.insert(tup)
        }
      }
      rel.next_delta = TupleStore::new(rel.arity)
    }

    // 2. Seed initial delta round for recursive rules if any relation in stratum
    // has EDB facts or non-recursive derivations, or run 1 full pass first.
    if !rec_rules.is_empty() {
      // Initial round: evaluate recursive rules over current total to seed delta
      for ri = 0; ri < rec_rules.length(); ri = ri + 1 {
        let r = rec_rules[ri]
        let plan = plan_rule_join(r, relations, -1)
        join_cost_sum = join_cost_sum + plan.estimated_cost
        let _ = execute_join_plan(r, plan, relations)
        rules_fired = rules_fired + 1
      }
      let mut any_delta = false
      for si = 0; si < stratum_preds.length(); si = si + 1 {
        let added = relations[stratum_preds[si]].advance_round()
        if added > 0 {
          any_delta = true
        }
      }
      total_rounds = total_rounds + 1

      // Semi-naive delta loop: only join with delta tables!
      while any_delta {
        total_rounds = total_rounds + 1
        for ri = 0; ri < rec_rules.length(); ri = ri + 1 {
          let r = rec_rules[ri]
          let h_scc = prog.preds[r.head.pred].scc_id
          for bi = 0; bi < r.body.length(); bi = bi + 1 {
            let lit = r.body[bi]
            if lit.positive && prog.preds[lit.atom.pred].scc_id == h_scc {
              if relations[lit.atom.pred].delta.len() > 0 {
                let plan = plan_rule_join(r, relations, bi)
                join_cost_sum = join_cost_sum + plan.estimated_cost
                let _ = execute_join_plan(r, plan, relations)
                rules_fired = rules_fired + 1
              }
            }
          }
        }

        any_delta = false
        for si = 0; si < stratum_preds.length(); si = si + 1 {
          let added = relations[stratum_preds[si]].advance_round()
          if added > 0 {
            any_delta = true
          }
        }
      }
    }
  }

  let mut total_tuples = 0
  for pi = 0; pi < relations.length(); pi = pi + 1 {
    total_tuples = total_tuples + relations[pi].total.len()
  }

  (
    relations,
    { rounds: total_rounds, rules_fired, total_tuples, join_cost_sum },
  )
}
