///|
pub struct Prod {
  id : Int
  lhs : Int
  rhs : Array[Int]
}

///|
pub enum GlrAction {
  Shift(Int)
  Reduce(Int)
  Accept
} derive(Eq, Hash)

///|
pub struct Grammar {
  num_terms : Int // terminals are [0 .. num_terms - 1], EOF is num_terms - 1
  num_syms : Int  // nonterminals are [num_terms .. num_syms - 1], augmented S' = num_syms - 1
  eof_sym : Int
  start_nt : Int
  prods : Array[Prod]
  sym_names : Array[String]
}

///|
pub struct GlrTable {
  grammar : Grammar
  num_states : Int
  // actions[state * num_terms + term] -> Array[GlrAction]
  actions : Array[Array[GlrAction]]
  // gotos[state * num_nts + nt_idx] -> next_state (-1 if none)
  gotos : Array[Int]
}

///|
priv struct LrItem {
  prod_id : Int
  dot : Int
} derive(Eq, Hash, Compare)

///|
fn encode_item(prod_id : Int, dot : Int) -> Int {
  (prod_id << 8) | dot
}

///|
fn item_prod(code : Int) -> Int {
  code >> 8
}

///|
fn item_dot(code : Int) -> Int {
  code & 0xFF
}

///|
fn compute_closure(g : Grammar, seed : Array[Int]) -> Array[Int] {
  let set : @hashset.HashSet[Int] = @hashset.new()
  let queue : @deque.Deque[Int] = @deque.new()
  for code in seed {
    if !set.contains(code) {
      set.add(code)
      queue.push_back(code)
    }
  }
  while !queue.is_empty() {
    let code = queue.pop_front().unwrap()
    let p = g.prods[item_prod(code)]
    let d = item_dot(code)
    if d < p.rhs.length() {
      let sym = p.rhs[d]
      if sym >= g.num_terms {
        for q in g.prods {
          if q.lhs == sym {
            let ncode = encode_item(q.id, 0)
            if !set.contains(ncode) {
              set.add(ncode)
              queue.push_back(ncode)
            }
          }
        }
      }
    }
  }
  let res : Array[Int] = []
  for code in set {
    res.push(code)
  }
  res.sort()
  res
}

///|
fn compute_goto_kernel(g : Grammar, items : Array[Int], sym : Int) -> Array[Int] {
  let kernel : Array[Int] = []
  for code in items {
    let p = g.prods[item_prod(code)]
    let d = item_dot(code)
    if d < p.rhs.length() && p.rhs[d] == sym {
      kernel.push(encode_item(p.id, d + 1))
    }
  }
  kernel
}

///|
fn items_key(items : Array[Int]) -> String {
  let buf = StringBuilder::new()
  for i = 0; i < items.length(); i = i + 1 {
    if i > 0 {
      buf.write_char(',')
    }
    buf.write_string(items[i].to_string())
  }
  buf.to_string()
}

///|
fn compute_nullable_and_first(g : Grammar) -> (Array[Bool], Array[@hashset.HashSet[Int]]) {
  let nullable = Array::make(g.num_syms, false)
  let mut changed = true
  while changed {
    changed = false
    for p in g.prods {
      if !nullable[p.lhs] {
        let mut all_null = true
        for sym in p.rhs {
          if !nullable[sym] {
            all_null = false
            break
          }
        }
        if all_null {
          nullable[p.lhs] = true
          changed = true
        }
      }
    }
  }
  let first : Array[@hashset.HashSet[Int]] = []
  for i = 0; i < g.num_syms; i = i + 1 {
    let s : @hashset.HashSet[Int] = @hashset.new()
    if i < g.num_terms {
      s.add(i)
    }
    first.push(s)
  }
  changed = true
  while changed {
    changed = false
    for p in g.prods {
      for sym in p.rhs {
        for t in first[sym] {
          if !first[p.lhs].contains(t) {
            first[p.lhs].add(t)
            changed = true
          }
        }
        if !nullable[sym] {
          break
        }
      }
    }
  }
  (nullable, first)
}

///|
fn compute_follow(
  g : Grammar,
  nullable : Array[Bool],
  first : Array[@hashset.HashSet[Int]],
) -> Array[@hashset.HashSet[Int]] {
  let follow : Array[@hashset.HashSet[Int]] = []
  for _i = 0; _i < g.num_syms; _i = _i + 1 {
    follow.push(@hashset.new())
  }
  follow[g.start_nt].add(g.eof_sym)
  let mut changed = true
  while changed {
    changed = false
    for p in g.prods {
      let n = p.rhs.length()
      for i = 0; i < n; i = i + 1 {
        let b = p.rhs[i]
        if b >= g.num_terms {
          let mut suffix_null = true
          for j = i + 1; j < n; j = j + 1 {
            let s = p.rhs[j]
            for t in first[s] {
              if !follow[b].contains(t) {
                follow[b].add(t)
                changed = true
              }
            }
            if !nullable[s] {
              suffix_null = false
              break
            }
          }
          if suffix_null {
            for t in follow[p.lhs] {
              if !follow[b].contains(t) {
                follow[b].add(t)
                changed = true
              }
            }
          }
        }
      }
    }
  }
  follow
}

///|
/// Builds an SLR(1)-filtered conflict-preserving GLR parse table.
/// Shift-reduce and reduce-reduce conflicts are preserved in `actions`.
pub fn build_glr_table(g : Grammar) -> GlrTable {
  let (nullable, first) = compute_nullable_and_first(g)
  let follow = compute_follow(g, nullable, first)

  let states : Array[Array[Int]] = []
  let state_map : @hashmap.HashMap[String, Int] = @hashmap.new()
  let transitions : Array[Array[(Int, Int)]] = [] // (sym, next_state)

  let s0 = compute_closure(g, [encode_item(0, 0)])
  let k0 = items_key(s0)
  states.push(s0)
  state_map.set(k0, 0)
  transitions.push([])

  let mut idx = 0
  while idx < states.length() {
    let cur = states[idx]
    for sym = 0; sym < g.num_syms; sym = sym + 1 {
      if sym == g.eof_sym {
        continue
      }
      let kern = compute_goto_kernel(g, cur, sym)
      if kern.length() > 0 {
        let next_items = compute_closure(g, kern)
        let nkey = items_key(next_items)
        let next_id = match state_map.get(nkey) {
          Some(existing) => existing
          None => {
            let nid = states.length()
            states.push(next_items)
            state_map.set(nkey, nid)
            transitions.push([])
            nid
          }
        }
        transitions[idx].push((sym, next_id))
      }
    }
    idx += 1
  }

  let num_states = states.length()
  let num_nts = g.num_syms - g.num_terms
  let actions : Array[Array[GlrAction]] = []
  for _i = 0; _i < num_states * g.num_terms; _i = _i + 1 {
    actions.push([])
  }
  let gotos = Array::make(num_states * num_nts, -1)

  for st = 0; st < num_states; st = st + 1 {
    for tr in transitions[st] {
      let (sym, next_st) = tr
      if sym < g.num_terms {
        let slot = st * g.num_terms + sym
        actions[slot].push(Shift(next_st))
      } else {
        let nt_idx = sym - g.num_terms
        gotos[st * num_nts + nt_idx] = next_st
      }
    }
    for code in states[st] {
      let p = g.prods[item_prod(code)]
      let d = item_dot(code)
      if d == p.rhs.length() {
        if p.id == 0 {
          let slot = st * g.num_terms + g.eof_sym
          actions[slot].push(Accept)
        } else {
          for t in follow[p.lhs] {
            let slot = st * g.num_terms + t
            let act = Reduce(p.id)
            if !actions[slot].contains(act) {
              actions[slot].push(act)
            }
          }
        }
      }
    }
  }
  { grammar: g, num_states, actions, gotos }
}
