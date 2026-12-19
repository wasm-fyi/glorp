///|
/// Main CDCL + Unfounded-Set Loop-Nogood ASP Solver and Model Enumerator.

pub struct SolveResult {
  models_found : Int
  unsat : Bool
  conflicts : Int
  decisions : Int
  propagations : Int
  ufs_loops : Int
  digest : UInt64
}

fn pick_decision_lit(st : SolverState) -> Int {
  while !st.vsids.is_empty() {
    let top = st.vsids.pop().unwrap()
    if st.vals[top.var_id] == 0 {
      st.decisions = st.decisions + 1
      return top.var_id * 2 + st.phase[top.var_id]
    }
  }
  for v = 1; v <= st.num_vars; v = v + 1 {
    if st.vals[v] == 0 {
      st.decisions = st.decisions + 1
      return v * 2 + st.phase[v]
    }
  }
  -1
}

fn extract_and_verify_model(st : SolverState) -> (Bool, UInt64) {
  let n = st.prog.num_atoms
  let model : Array[Bool] = Array::make(n + 1, false)
  let mut h : UInt64 = 0x517cc1b727220a95UL
  for a = 1; a <= n; a = a + 1 {
    if st.vals[a] == 1 {
      model[a] = true
      h = (h * 1099511628211UL) ^ a.to_uint64()
    }
  }
  let ok = verify_stable_model(st.prog, model)
  (ok, h)
}

fn resolve_conflict(st : SolverState, init_confl : Int) -> Bool {
  let mut confl = init_confl
  while confl >= 0 {
    // Ensure cur_level matches the highest decision level of any literal in confl
    let ng = st.nogoods[confl]
    let mut max_lvl = 0
    for i = 0; i < ng.lits.length(); i = i + 1 {
      let lv = st.level[lit_var(ng.lits[i])]
      if lv > max_lvl {
        max_lvl = lv
      }
    }
    if max_lvl == 0 {
      return false
    }
    if max_lvl < st.cur_level() {
      st.backjump(max_lvl)
    }
    let (learned, bt_lvl) = st.analyze_conflict(confl)
    st.backjump(bt_lvl)
    confl = st.add_nogood(learned, true)
  }
  true
}

///|
/// CDCL + UFS search step.
fn search_step(
  st : SolverState,
  max_models : Int,
  models_found : Int,
  digest : UInt64,
) -> (Int, UInt64) {
  let mut models = models_found
  let mut h = digest
  while true {
    let confl = st.propagate()
    if confl >= 0 {
      if !resolve_conflict(st, confl) {
        return (models, h)
      }
      continue
    }

    // Check Unfounded Sets on non-false atoms
    let ufs_rc = detect_and_learn_ufs(st)
    if ufs_rc >= 0 {
      if !resolve_conflict(st, ufs_rc) {
        return (models, h)
      }
      continue
    } else if ufs_rc == -2 {
      continue
    }

    let dec = pick_decision_lit(st)
    if dec >= 0 {
      st.trail_lim.push(st.trail.length())
      ignore(st.enqueue(dec, -1))
      continue
    }

    // Full assignment reached & no unfounded sets!
    let (valid, mh) = extract_and_verify_model(st)
    if !valid {
      panic()
    }
    models = models + 1
    h = (h * 1099511628211UL) ^ mh
    if models >= max_models {
      return (models, h)
    }

    // Add blocking nogood over current atom assignment to enumerate next stable model
    let block_lits : Array[Int] = []
    for a = 1; a <= st.prog.num_atoms; a = a + 1 {
      if st.vals[a] == 1 {
        block_lits.push(lit_pos(a))
      } else {
        block_lits.push(lit_neg(a))
      }
    }
    if st.cur_level() == 0 {
      return (models, h)
    }
    st.backjump(0)
    let brc = st.add_nogood(block_lits, false)
    if brc >= 0 {
      return (models, h)
    }
  }
  (models, h)
}

pub fn solve_asp(prog : AspProgram, max_models : Int) -> SolveResult {
  let st = SolverState::new(prog)
  // Check if initial unit nogoods conflicted at level 0
  let (models_found, digest) = if st.init_conflict || st.propagate() >= 0 {
    (0, 0xBAD0_0000_0000_0000UL)
  } else {
    search_step(st, max_models, 0, 0xCBF2_9CE4_8422_2325UL)
  }
  {
    models_found,
    unsat: models_found == 0,
    conflicts: st.conflicts,
    decisions: st.decisions,
    propagations: st.propagations,
    ufs_loops: st.ufs_loops_added,
    digest,
  }
}
