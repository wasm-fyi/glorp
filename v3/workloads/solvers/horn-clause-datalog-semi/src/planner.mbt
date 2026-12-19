// ============================================================================
// Cost-Based Join-Order Planner for Semi-Naive Rule Evaluation
// ============================================================================

///|
pub struct PlannedAtom {
  lit_idx : Int
  use_delta : Bool
  // Bound column mode: -2 = full scan, -1 = pair01 index, >=0 = col index
  probe_col : Int
}

///|
pub struct JoinPlan {
  steps : Array[PlannedAtom]
  neg_lits : Array[Int]
  filters : Array[Int]
  estimated_cost : Int
}

///|
fn collect_term_vars(t : Term, out : Array[Int]) -> Unit {
  match t {
    Var(v) =>
      if !out.contains(v) {
        out.push(v)
      }
    Const(_) => ()
  }
}

///|
/// Greedy selectivity-driven join-order planner:
/// Given a rule and which body literal `delta_pos` uses the delta table (-1 for
/// non-recursive full evaluation), picks the cheapest next positive literal at
/// each step based on table size and bound-variable / constant index availability.
pub fn plan_rule_join(
  rule : Rule,
  relations : Array[Relation],
  delta_pos : Int,
) -> JoinPlan {
  let pos_indices : Array[Int] = []
  let neg_lits : Array[Int] = []
  for bi = 0; bi < rule.body.length(); bi = bi + 1 {
    if rule.body[bi].positive {
      pos_indices.push(bi)
    } else {
      neg_lits.push(bi)
    }
  }

  let used = Array::make(pos_indices.length(), false)
  let bound_vars : @hashmap.HashMap[Int, Bool] = @hashmap.HashMap::from_array(
    [],
  )
  let steps : Array[PlannedAtom] = []
  let mut total_cost = 0

  for _step = 0; _step < pos_indices.length(); _step = _step + 1 {
    let mut best_k = -1
    let mut best_cost = 1_000_000_000
    let mut best_probe = -2

    for k = 0; k < pos_indices.length(); k = k + 1 {
      if used[k] {
        continue
      }
      let bi = pos_indices[k]
      let atom = rule.body[bi].atom
      let rel = relations[atom.pred]
      let is_delta = bi == delta_pos
      let store = if is_delta { rel.delta } else { rel.total }
      let card = store.len()

      // Determine best available index probe on bound args / constants
      let mut bound0 = false
      let mut bound1 = false
      let mut best_col = -2
      let mut bound_count = 0

      for c = 0; c < atom.args.length(); c = c + 1 {
        let is_b = match atom.args[c] {
          Const(_) => true
          Var(v) => bound_vars.contains(v)
        }
        if is_b {
          bound_count = bound_count + 1
          if best_col == -2 {
            best_col = c
          }
          if c == 0 {
            bound0 = true
          }
          if c == 1 {
            bound1 = true
          }
        }
      }

      let probe_mode = if atom.args.length() >= 2 && bound0 && bound1 {
        -1
      } else {
        best_col
      }

      // Cost heuristic: smaller relation & more bound columns strongly preferred
      let effective = if card == 0 {
        0
      } else if probe_mode == -1 {
        1 + card / 64
      } else if probe_mode >= 0 {
        let fanout = card / 8 + 1
        fanout / (if bound_count > 1 { 2 } else { 1 }) + 1
      } else {
        card + 1
      }

      // Slight preference to start from delta relation when unindexed
      let cost = if is_delta && probe_mode == -2 {
        effective / 2
      } else {
        effective
      }

      if cost < best_cost {
        best_cost = cost
        best_k = k
        best_probe = probe_mode
      }
    }

    if best_k < 0 {
      break
    }
    used[best_k] = true
    let chosen_bi = pos_indices[best_k]
    let chosen_atom = rule.body[chosen_bi].atom
    steps.push({
      lit_idx: chosen_bi,
      use_delta: chosen_bi == delta_pos,
      probe_col: best_probe,
    })
    total_cost = total_cost + best_cost

    for c = 0; c < chosen_atom.args.length(); c = c + 1 {
      let vs : Array[Int] = []
      collect_term_vars(chosen_atom.args[c], vs)
      for vi = 0; vi < vs.length(); vi = vi + 1 {
        bound_vars[vs[vi]] = true
      }
    }
  }

  let filters : Array[Int] = []
  for fi = 0; fi < rule.filters.length(); fi = fi + 1 {
    filters.push(fi)
  }

  { steps, neg_lits, filters, estimated_cost: total_cost }
}
