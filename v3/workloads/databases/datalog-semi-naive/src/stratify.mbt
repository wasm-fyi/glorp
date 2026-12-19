// ============================================================================
// Tarjan SCC Stratification Analyzer for Stratified Negation
// ============================================================================

priv struct DepEdge {
  to_pred : Int
  is_neg : Bool
}

priv struct Stratum {
  preds : Array[Int]
  rules : Array[Rule]
  is_recursive : Bool
}

fn stratify_program(prog : DatalogProgram) -> (Bool, Array[Stratum]) {
  let n = prog.relations.length()
  let adj : Array[Array[DepEdge]] = Array::make(n, [])
  for i = 0; i < n; i = i + 1 {
    adj[i] = []
  }

  // Dependency edge: body_pred -> head_pred (so earlier strata compute body_pred first)
  let has_self_loop = Array::make(n, false)
  for r = 0; r < prog.rules.length(); r = r + 1 {
    let rule = prog.rules[r]
    let h = rule.head.pred
    for b = 0; b < rule.body.length(); b = b + 1 {
      match rule.body[b] {
        Pos(a) => {
          adj[a.pred].push({ to_pred: h, is_neg: false })
          if a.pred == h {
            has_self_loop[h] = true
          }
        }
        Neg(a) => {
          adj[a.pred].push({ to_pred: h, is_neg: true })
          if a.pred == h {
            return (false, [])
          }
        }
        _ => ()
      }
    }
  }

  // Tarjan's SCC algorithm
  let index_arr = Array::make(n, -1)
  let lowlink = Array::make(n, 0)
  let on_stack = Array::make(n, false)
  let stack : Array[Int] = []
  let sccs : Array[Array[Int]] = []
  let pred_to_scc = Array::make(n, -1)
  let mut cur_idx = 0

  fn strongconnect(v : Int) -> Unit {
    index_arr[v] = cur_idx
    lowlink[v] = cur_idx
    cur_idx = cur_idx + 1
    stack.push(v)
    on_stack[v] = true

    for i = 0; i < adj[v].length(); i = i + 1 {
      let w = adj[v][i].to_pred
      if index_arr[w] < 0 {
        strongconnect(w)
        if lowlink[w] < lowlink[v] {
          lowlink[v] = lowlink[w]
        }
      } else if on_stack[w] {
        if index_arr[w] < lowlink[v] {
          lowlink[v] = index_arr[w]
        }
      }
    }

    if lowlink[v] == index_arr[v] {
      let comp : Array[Int] = []
      let sid = sccs.length()
      while true {
        match stack.pop() {
          None => break
          Some(w) => {
            on_stack[w] = false
            pred_to_scc[w] = sid
            comp.push(w)
            if w == v {
              break
            }
          }
        }
      }
      sccs.push(comp)
    }
  }

  for v = 0; v < n; v = v + 1 {
    if index_arr[v] < 0 {
      strongconnect(v)
    }
  }

  // Reject if any negative edge stays within the same SCC
  for u = 0; u < n; u = u + 1 {
    for i = 0; i < adj[u].length(); i = i + 1 {
      let e = adj[u][i]
      if e.is_neg && pred_to_scc[u] == pred_to_scc[e.to_pred] {
        return (false, [])
      }
    }
  }

  // Tarjan emits SCCs in reverse topological order -> reverse to get topological order!
  let num_sccs = sccs.length()
  let rev_sccs : Array[Array[Int]] = []
  let rev_map = Array::make(n, 0)
  for i = 0; i < num_sccs; i = i + 1 {
    let orig_idx = num_sccs - 1 - i
    let comp = sccs[orig_idx]
    rev_sccs.push(comp)
    for j = 0; j < comp.length(); j = j + 1 {
      rev_map[comp[j]] = i
    }
  }

  let stratum_rules : Array[Array[Rule]] = Array::make(num_sccs, [])
  for i = 0; i < num_sccs; i = i + 1 {
    stratum_rules[i] = []
  }
  for r = 0; r < prog.rules.length(); r = r + 1 {
    let rule = prog.rules[r]
    let sid = rev_map[rule.head.pred]
    stratum_rules[sid].push(rule)
  }

  let strata : Array[Stratum] = []
  for i = 0; i < num_sccs; i = i + 1 {
    let comp = rev_sccs[i]
    let rec = comp.length() > 1 || (comp.length() == 1 && has_self_loop[comp[0]])
    strata.push({ preds: comp, rules: stratum_rules[i], is_recursive: rec })
  }
  (true, strata)
}
