// ============================================================================
// Datalog AST, Dependency Graph & Tarjan SCC Stratification
// ============================================================================

///|
pub suberror DatalogError {
  UnstratifiableNegation(Int)
  ArityMismatch(Int)
}

///|
pub enum Term {
  Var(Int)
  Const(Int)
}

///|
pub struct Atom {
  pred : Int
  args : Array[Term]
}

///|
pub struct Literal {
  positive : Bool
  atom : Atom
}

///|
pub enum CmpOp {
  Eq
  Neq
  Lt
  Le
}

///|
pub struct Filter {
  op : CmpOp
  lhs : Term
  rhs : Term
}

///|
pub struct Rule {
  head : Atom
  body : Array[Literal]
  filters : Array[Filter]
  mut stratum : Int
  mut recursive : Bool
}

///|
pub struct PredMeta {
  id : Int
  arity : Int
  mut stratum : Int
  mut scc_id : Int
}

///|
pub struct Program {
  preds : Array[PredMeta]
  facts : Array[(Int, Array[Int])]
  rules : Array[Rule]
  mut max_stratum : Int
  mut scc_count : Int
}

///|
pub fn Program::new(arities : Array[Int]) -> Program {
  let preds : Array[PredMeta] = []
  for i = 0; i < arities.length(); i = i + 1 {
    preds.push({ id: i, arity: arities[i], stratum: 0, scc_id: 0 })
  }
  { preds, facts: [], rules: [], max_stratum: 0, scc_count: 0 }
}

///|
pub fn Program::add_fact(
  self : Program,
  pred : Int,
  tuple : Array[Int],
) -> Unit {
  self.facts.push((pred, tuple))
}

///|
pub fn Program::add_rule(
  self : Program,
  head : Atom,
  body : Array[Literal],
  filters : Array[Filter],
) -> Unit {
  self.rules.push({ head, body, filters, stratum: 0, recursive: false })
}

///|
/// Stratify predicates and rules using Tarjan's Strongly Connected Components
/// over the predicate dependency graph (positive and negative edges).
/// Raises UnstratifiableNegation if a negative dependency lies inside an SCC.
pub fn Program::stratify(self : Program) -> Unit raise DatalogError {
  let n = self.preds.length()
  // Validate arities first
  for ri = 0; ri < self.rules.length(); ri = ri + 1 {
    let r = self.rules[ri]
    if r.head.args.length() != self.preds[r.head.pred].arity {
      raise ArityMismatch(r.head.pred)
    }
    for bi = 0; bi < r.body.length(); bi = bi + 1 {
      let lit = r.body[bi]
      if lit.atom.args.length() != self.preds[lit.atom.pred].arity {
        raise ArityMismatch(lit.atom.pred)
      }
    }
  }

  // Adjacency: pred -> list of (dep_pred, is_negative)
  let adj : Array[Array[(Int, Bool)]] = []
  for _i = 0; _i < n; _i = _i + 1 {
    adj.push([])
  }
  for ri = 0; ri < self.rules.length(); ri = ri + 1 {
    let r = self.rules[ri]
    let h = r.head.pred
    for bi = 0; bi < r.body.length(); bi = bi + 1 {
      let lit = r.body[bi]
      adj[h].push((lit.atom.pred, !lit.positive))
    }
  }

  // Tarjan SCC
  let index_arr = Array::make(n, -1)
  let lowlink = Array::make(n, 0)
  let on_stack = Array::make(n, false)
  let stack : Array[Int] = []
  let sccs : Array[Array[Int]] = []
  let mut cur_index = 0

  fn strongconnect(v : Int) -> Unit {
    index_arr[v] = cur_index
    lowlink[v] = cur_index
    cur_index = cur_index + 1
    stack.push(v)
    on_stack[v] = true

    let edges = adj[v]
    for ei = 0; ei < edges.length(); ei = ei + 1 {
      let (w, _) = edges[ei]
      if index_arr[w] == -1 {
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
      while true {
        let w = stack.pop().unwrap()
        on_stack[w] = false
        comp.push(w)
        if w == v {
          break
        }
      }
      sccs.push(comp)
    }
  }

  for v = 0; v < n; v = v + 1 {
    if index_arr[v] == -1 {
      strongconnect(v)
    }
  }

  // Tarjan emits SCCs in reverse topological order (dependencies first)
  self.scc_count = sccs.length()
  for sid = 0; sid < sccs.length(); sid = sid + 1 {
    let comp = sccs[sid]
    for ci = 0; ci < comp.length(); ci = ci + 1 {
      self.preds[comp[ci]].scc_id = sid
    }
  }

  // Compute stratum per SCC via DAG longest-path of negative dependencies
  let scc_stratum = Array::make(sccs.length(), 0)
  for sid = 0; sid < sccs.length(); sid = sid + 1 {
    let comp = sccs[sid]
    let mut s = 0
    for ci = 0; ci < comp.length(); ci = ci + 1 {
      let u = comp[ci]
      let edges = adj[u]
      for ei = 0; ei < edges.length(); ei = ei + 1 {
        let (dep, is_neg) = edges[ei]
        let dep_scc = self.preds[dep].scc_id
        if dep_scc == sid {
          if is_neg {
            raise UnstratifiableNegation(u)
          }
        } else {
          let cand = scc_stratum[dep_scc] + (if is_neg { 1 } else { 0 })
          if cand > s {
            s = cand
          }
        }
      }
    }
    scc_stratum[sid] = s
    for ci = 0; ci < comp.length(); ci = ci + 1 {
      self.preds[comp[ci]].stratum = s
    }
  }

  let mut max_s = 0
  for i = 0; i < n; i = i + 1 {
    if self.preds[i].stratum > max_s {
      max_s = self.preds[i].stratum
    }
  }
  self.max_stratum = max_s

  for ri = 0; ri < self.rules.length(); ri = ri + 1 {
    let r = self.rules[ri]
    let h_scc = self.preds[r.head.pred].scc_id
    r.stratum = self.preds[r.head.pred].stratum
    let mut is_rec = false
    for bi = 0; bi < r.body.length(); bi = bi + 1 {
      let lit = r.body[bi]
      if lit.positive && self.preds[lit.atom.pred].scc_id == h_scc {
        is_rec = true
      }
    }
    r.recursive = is_rec
  }
}
