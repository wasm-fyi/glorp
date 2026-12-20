// ============================================================================
// Semi-Naive Differential Fixpoint Evaluator
// ============================================================================

priv struct EvalStats {
  strata_count : Int
  mut fixpoint_iters : Int
  mut rule_evals : Int
  mut trie_probes : Int
  mut derived_tuples : Int
}

fn eval_term(env : FixedArray[Int], bound : FixedArray[Bool], t : Term) -> Int? {
  match t {
    Const(c) => Some(c)
    Var(vid) => if bound[vid] { Some(env[vid]) } else { None }
  }
}

fn match_tuple(
  tup : FixedArray[Int],
  terms : Array[Term],
  env : FixedArray[Int],
  bound : FixedArray[Bool],
  undo_vars : Array[Int],
) -> Bool {
  for i = 0; i < terms.length(); i = i + 1 {
    match terms[i] {
      Const(c) => {
        if tup[i] != c {
          return false
        }
      }
      Var(vid) => {
        if bound[vid] {
          if env[vid] != tup[i] {
            return false
          }
        } else {
          bound[vid] = true
          env[vid] = tup[i]
          undo_vars.push(vid)
        }
      }
    }
  }
  true
}

fn check_filters_and_negs(
  prog : DatalogProgram,
  negs : Array[Atom],
  cmps : Array[BodyLit],
  env : FixedArray[Int],
  bound : FixedArray[Bool],
) -> Bool {
  for i = 0; i < cmps.length(); i = i + 1 {
    match cmps[i] {
      Neq(t1, t2) => {
        match (eval_term(env, bound, t1), eval_term(env, bound, t2)) {
          (Some(v1), Some(v2)) => if v1 == v2 { return false }
          _ => return false
        }
      }
      Lt(t1, t2) => {
        match (eval_term(env, bound, t1), eval_term(env, bound, t2)) {
          (Some(v1), Some(v2)) => if v1 >= v2 { return false }
          _ => return false
        }
      }
      _ => ()
    }
  }
  for i = 0; i < negs.length(); i = i + 1 {
    let na = negs[i]
    let t = FixedArray::make(na.terms.length(), 0)
    for j = 0; j < na.terms.length(); j = j + 1 {
      match eval_term(env, bound, na.terms[j]) {
        Some(v) => t[j] = v
        None => return false
      }
    }
    if prog.relations[na.pred].full.contains(t) {
      return false
    }
  }
  true
}

fn eval_join_rec(
  prog : DatalogProgram,
  rule : Rule,
  pos_atoms : Array[Atom],
  use_delta_idx : Int, // -1 means all use `full`
  atom_pos : Int,
  negs : Array[Atom],
  cmps : Array[BodyLit],
  env : FixedArray[Int],
  bound : FixedArray[Bool],
  stats : EvalStats,
) -> Unit {
  if atom_pos == pos_atoms.length() {
    if !check_filters_and_negs(prog, negs, cmps, env, bound) {
      return
    }
    let ht = FixedArray::make(rule.head.terms.length(), 0)
    for i = 0; i < rule.head.terms.length(); i = i + 1 {
      match eval_term(env, bound, rule.head.terms[i]) {
        Some(v) => ht[i] = v
        None => return
      }
    }
    if prog.relations[rule.head.pred].propose_new(ht) {
      stats.derived_tuples = stats.derived_tuples + 1
    }
    return
  }

  let atom = pos_atoms[atom_pos]
  let rel = prog.relations[atom.pred]
  let tset = if atom_pos == use_delta_idx { rel.delta } else { rel.full }
  if tset.rows.length() == 0 {
    return
  }

  let b0 = if atom.terms.length() >= 1 { eval_term(env, bound, atom.terms[0]) } else { None }
  let b1 = if atom.terms.length() >= 2 { eval_term(env, bound, atom.terms[1]) } else { None }

  stats.trie_probes = stats.trie_probes + 1
  match tset.probe_candidates(b0, b1) {
    Some(cands) => {
      for i = 0; i < cands.length(); i = i + 1 {
        let tup = tset.rows[cands[i]]
        let undo : Array[Int] = []
        if match_tuple(tup, atom.terms, env, bound, undo) {
          eval_join_rec(prog, rule, pos_atoms, use_delta_idx, atom_pos + 1, negs, cmps, env, bound, stats)
        }
        for u = 0; u < undo.length(); u = u + 1 {
          bound[undo[u]] = false
        }
      }
    }
    None => {
      for i = 0; i < tset.rows.length(); i = i + 1 {
        let tup = tset.rows[i]
        let undo : Array[Int] = []
        if match_tuple(tup, atom.terms, env, bound, undo) {
          eval_join_rec(prog, rule, pos_atoms, use_delta_idx, atom_pos + 1, negs, cmps, env, bound, stats)
        }
        for u = 0; u < undo.length(); u = u + 1 {
          bound[undo[u]] = false
        }
      }
    }
  }
}

fn eval_rule_full(prog : DatalogProgram, rule : Rule, stats : EvalStats) -> Unit {
  let pos : Array[Atom] = []
  let negs : Array[Atom] = []
  let cmps : Array[BodyLit] = []
  for i = 0; i < rule.body.length(); i = i + 1 {
    match rule.body[i] {
      Pos(a) => pos.push(a)
      Neg(a) => negs.push(a)
      Neq(_, _) | Lt(_, _) => cmps.push(rule.body[i])
    }
  }
  stats.rule_evals = stats.rule_evals + 1
  let env = FixedArray::make(16, 0)
  let bound = FixedArray::make(16, false)
  eval_join_rec(prog, rule, pos, -1, 0, negs, cmps, env, bound, stats)
}

fn eval_rule_semi_naive(
  prog : DatalogProgram,
  rule : Rule,
  in_stratum : FixedArray[Bool],
  stats : EvalStats,
) -> Unit {
  let pos : Array[Atom] = []
  let negs : Array[Atom] = []
  let cmps : Array[BodyLit] = []
  for i = 0; i < rule.body.length(); i = i + 1 {
    match rule.body[i] {
      Pos(a) => pos.push(a)
      Neg(a) => negs.push(a)
      Neq(_, _) | Lt(_, _) => cmps.push(rule.body[i])
    }
  }
  let env = FixedArray::make(16, 0)
  let bound = FixedArray::make(16, false)

  // Differential expansion: for each positive atom belonging to current recursive stratum,
  // evaluate joining its `delta` against `full` of all other positive atoms!
  for d_idx = 0; d_idx < pos.length(); d_idx = d_idx + 1 {
    if !in_stratum[pos[d_idx].pred] {
      continue
    }
    if prog.relations[pos[d_idx].pred].delta.rows.length() == 0 {
      continue
    }
    stats.rule_evals = stats.rule_evals + 1
    // Reorder so the delta atom is evaluated first when unconstrained, or keep order if first is bound
    // Moving delta atom to front of join plan gives immediate delta-driven pruning!
    if d_idx == 0 {
      eval_join_rec(prog, rule, pos, 0, 0, negs, cmps, env, bound, stats)
    } else {
      let reordered : Array[Atom] = [pos[d_idx]]
      for j = 0; j < pos.length(); j = j + 1 {
        if j != d_idx {
          reordered.push(pos[j])
        }
      }
      eval_join_rec(prog, rule, reordered, 0, 0, negs, cmps, env, bound, stats)
    }
  }
}

fn evaluate_datalog(prog : DatalogProgram) -> (Bool, EvalStats) {
  let (ok, strata) = stratify_program(prog)
  if !ok {
    return (false, { strata_count: 0, fixpoint_iters: 0, rule_evals: 0, trie_probes: 0, derived_tuples: 0 })
  }

  let stats : EvalStats = {
    strata_count: strata.length(),
    fixpoint_iters: 0,
    rule_evals: 0,
    trie_probes: 0,
    derived_tuples: 0,
  }

  let num_rels = prog.relations.length()

  for s = 0; s < strata.length(); s = s + 1 {
    let st = strata[s]
    if st.rules.length() == 0 {
      continue
    }

    let in_stratum = FixedArray::make(num_rels, false)
    for i = 0; i < st.preds.length(); i = i + 1 {
      in_stratum[st.preds[i]] = true
    }

    if !st.is_recursive {
      for r = 0; r < st.rules.length(); r = r + 1 {
        eval_rule_full(prog, st.rules[r], stats)
      }
      for i = 0; i < st.preds.length(); i = i + 1 {
        ignore(prog.relations[st.preds[i]].promote_delta())
      }
      continue
    }

    // Recursive stratum:
    // Step 1: Evaluate non-recursive / base rules (rules with no body predicate in this stratum)
    for r = 0; r < st.rules.length(); r = r + 1 {
      let rule = st.rules[r]
      let mut touches_stratum = false
      for b = 0; b < rule.body.length(); b = b + 1 {
        match rule.body[b] {
          Pos(a) => if in_stratum[a.pred] { touches_stratum = true }
          _ => ()
        }
      }
      if !touches_stratum {
        eval_rule_full(prog, rule, stats)
      }
    }
    let mut active = false
    for i = 0; i < st.preds.length(); i = i + 1 {
      let p = st.preds[i]
      if prog.relations[p].promote_delta() > 0 || prog.relations[p].delta.rows.length() > 0 {
        active = true
      }
    }

    // Step 2: Semi-naive fixpoint loop until all deltas in stratum are empty
    while active {
      stats.fixpoint_iters = stats.fixpoint_iters + 1
      for r = 0; r < st.rules.length(); r = r + 1 {
        eval_rule_semi_naive(prog, st.rules[r], in_stratum, stats)
      }
      active = false
      for i = 0; i < st.preds.length(); i = i + 1 {
        if prog.relations[st.preds[i]].promote_delta() > 0 {
          active = true
        }
      }
    }
  }

  (true, stats)
}
