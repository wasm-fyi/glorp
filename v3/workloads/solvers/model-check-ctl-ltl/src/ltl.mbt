// LTL AST, NNF conversion, and GPVW Tableau -> Degeneralized Buchi Automaton compiler

#derive(Eq, Hash)
priv enum Ltl {
  LTrue
  LFalse
  LProp(Int)
  LNot(Ltl)
  LAnd(Ltl, Ltl)
  LOr(Ltl, Ltl)
  LNext(Ltl)
  LUntil(Ltl, Ltl)
  LRelease(Ltl, Ltl)
  LGlobally(Ltl)
  LEventually(Ltl)
}

fn ltl_implies(a : Ltl, b : Ltl) -> Ltl {
  LOr(LNot(a), b)
}

fn to_nnf(f : Ltl) -> Ltl {
  match f {
    LTrue => LTrue
    LFalse => LFalse
    LProp(p) => LProp(p)
    LAnd(a, b) => LAnd(to_nnf(a), to_nnf(b))
    LOr(a, b) => LOr(to_nnf(a), to_nnf(b))
    LNext(a) => LNext(to_nnf(a))
    LUntil(a, b) => LUntil(to_nnf(a), to_nnf(b))
    LRelease(a, b) => LRelease(to_nnf(a), to_nnf(b))
    LGlobally(a) => LRelease(LFalse, to_nnf(a))
    LEventually(a) => LUntil(LTrue, to_nnf(a))
    LNot(inner) =>
      match inner {
        LTrue => LFalse
        LFalse => LTrue
        LProp(p) => LNot(LProp(p))
        LNot(x) => to_nnf(x)
        LAnd(a, b) => LOr(to_nnf(LNot(a)), to_nnf(LNot(b)))
        LOr(a, b) => LAnd(to_nnf(LNot(a)), to_nnf(LNot(b)))
        LNext(a) => LNext(to_nnf(LNot(a)))
        LUntil(a, b) => LRelease(to_nnf(LNot(a)), to_nnf(LNot(b)))
        LRelease(a, b) => LUntil(to_nnf(LNot(a)), to_nnf(LNot(b)))
        LGlobally(a) => LUntil(LTrue, to_nnf(LNot(a)))
        LEventually(a) => LRelease(LFalse, to_nnf(LNot(a)))
      }
  }
}

fn collect_untils(f : Ltl, out : Array[(Ltl, Ltl)]) -> Unit {
  match f {
    LUntil(a, b) => {
      let pair = (a, b)
      if !out.contains(pair) {
        out.push(pair)
      }
      collect_untils(a, out)
      collect_untils(b, out)
    }
    LRelease(a, b) | LAnd(a, b) | LOr(a, b) => {
      collect_untils(a, out)
      collect_untils(b, out)
    }
    LNext(a) | LNot(a) | LGlobally(a) | LEventually(a) => collect_untils(a, out)
    LTrue | LFalse | LProp(_) => ()
  }
}

fn ltl_list_contains(xs : Array[Ltl], f : Ltl) -> Bool {
  for i = 0; i < xs.length(); i = i + 1 {
    if xs[i] == f {
      return true
    }
  }
  false
}

fn ltl_list_push_unique(xs : Array[Ltl], f : Ltl) -> Array[Ltl] {
  if ltl_list_contains(xs, f) {
    xs
  } else {
    let out = xs.copy()
    out.push(f)
    out
  }
}

priv struct GpvwNode {
  incoming : Array[Int] // -1 denotes initial marker
  curr : Array[Ltl]
  old : Array[Ltl]
  next : Array[Ltl]
}

priv struct TableauState {
  pos_mask : Int
  neg_mask : Int
  next_reqs : Array[Ltl]
  acc_mask : Int // bit j set iff satisfies generalized acceptance condition j
  incoming : Array[Int]
}

fn gpvw_expand(
  node : GpvwNode,
  untils : Array[(Ltl, Ltl)],
  states : Array[TableauState],
) -> Unit {
  if node.curr.length() == 0 {
    // Check if an existing state has identical old & next
    let mut pos = 0
    let mut neg = 0
    for i = 0; i < node.old.length(); i = i + 1 {
      match node.old[i] {
        LProp(p) => pos = pos | (1 << p)
        LNot(LProp(p)) => neg = neg | (1 << p)
        _ => ()
      }
    }
    if (pos & neg) != 0 {
      return
    }
    // Check if existing state has same (pos, neg, next_reqs) and old
    for s_idx = 0; s_idx < states.length(); s_idx = s_idx + 1 {
      let st = states[s_idx]
      if st.pos_mask == pos &&
        st.neg_mask == neg &&
        st.next_reqs == node.next {
        // Compute acceptance mask for this state
        let mut amask = 0
        for u = 0; u < untils.length(); u = u + 1 {
          let (ua, ub) = untils[u]
          let u_f = LUntil(ua, ub)
          if !ltl_list_contains(node.old, u_f) ||
            ltl_list_contains(node.old, ub) {
            amask = amask | (1 << u)
          }
        }
        if st.acc_mask == amask {
          for k = 0; k < node.incoming.length(); k = k + 1 {
            let inc = node.incoming[k]
            if !st.incoming.contains(inc) {
              st.incoming.push(inc)
            }
          }
          return
        }
      }
    }
    let new_id = states.length()
    let mut amask = 0
    for u = 0; u < untils.length(); u = u + 1 {
      let (ua, ub) = untils[u]
      let u_f = LUntil(ua, ub)
      if !ltl_list_contains(node.old, u_f) || ltl_list_contains(node.old, ub) {
        amask = amask | (1 << u)
      }
    }
    states.push({
      pos_mask: pos,
      neg_mask: neg,
      next_reqs: node.next.copy(),
      acc_mask: amask,
      incoming: node.incoming.copy(),
    })
    // Expand successors from next
    if node.next.length() > 0 || true {
      // Wait until all states from current queue are processed; handled by worklist below
      ignore(new_id)
    }
    return
  }

  let curr = node.curr.copy()
  let f = curr.pop().unwrap()
  if ltl_list_contains(node.old, f) {
    gpvw_expand({ ..node, curr }, untils, states)
    return
  }
  match f {
    LFalse => ()
    LTrue => gpvw_expand({ ..node, curr, old: ltl_list_push_unique(node.old, f) }, untils, states)
    LProp(p) => {
      if ltl_list_contains(node.old, LNot(LProp(p))) {
        ()
      } else {
        gpvw_expand({ ..node, curr, old: ltl_list_push_unique(node.old, f) }, untils, states)
      }
    }
    LNot(LProp(p)) => {
      if ltl_list_contains(node.old, LProp(p)) {
        ()
      } else {
        gpvw_expand({ ..node, curr, old: ltl_list_push_unique(node.old, f) }, untils, states)
      }
    }
    LAnd(a, b) => {
      let c2 = ltl_list_push_unique(ltl_list_push_unique(curr, a), b)
      gpvw_expand({ ..node, curr: c2, old: ltl_list_push_unique(node.old, f) }, untils, states)
    }
    LNext(a) => {
      gpvw_expand(
        {
          ..node,
          curr,
          old: ltl_list_push_unique(node.old, f),
          next: ltl_list_push_unique(node.next, a),
        },
        untils,
        states,
      )
    }
    LOr(a, b) => {
      let old2 = ltl_list_push_unique(node.old, f)
      gpvw_expand({ ..node, curr: ltl_list_push_unique(curr, a), old: old2 }, untils, states)
      gpvw_expand({ ..node, curr: ltl_list_push_unique(curr, b), old: old2 }, untils, states)
    }
    LUntil(a, b) => {
      let old2 = ltl_list_push_unique(node.old, f)
      // Branch 1: b holds now
      gpvw_expand({ ..node, curr: ltl_list_push_unique(curr, b), old: old2 }, untils, states)
      // Branch 2: a holds now and (a U b) holds next
      gpvw_expand(
        {
          ..node,
          curr: ltl_list_push_unique(curr, a),
          old: old2,
          next: ltl_list_push_unique(node.next, f),
        },
        untils,
        states,
      )
    }
    LRelease(a, b) => {
      let old2 = ltl_list_push_unique(node.old, f)
      // Branch 1: a and b hold now
      let c1 = ltl_list_push_unique(ltl_list_push_unique(curr, a), b)
      gpvw_expand({ ..node, curr: c1, old: old2 }, untils, states)
      // Branch 2: b holds now and (a R b) holds next
      gpvw_expand(
        {
          ..node,
          curr: ltl_list_push_unique(curr, b),
          old: old2,
          next: ltl_list_push_unique(node.next, f),
        },
        untils,
        states,
      )
    }
    _ => ()
  }
}

priv struct BuchiAuto {
  num_states : Int
  init_states : Array[Int]
  pos_mask : Array[Int]
  neg_mask : Array[Int]
  trans : Array[Array[Int]]
  is_accepting : Array[Bool]
}

fn ltl_to_nba(formula : Ltl) -> BuchiAuto {
  let nnf = to_nnf(formula)
  let untils : Array[(Ltl, Ltl)] = []
  collect_untils(nnf, untils)
  // Cap untils to 20 bits (sufficient for all LTL formulas here)
  let num_acc = untils.length()
  let states : Array[TableauState] = []
  let expanded_count = Ref(0)

  gpvw_expand(
    { incoming: [-1], curr: [nnf], old: [], next: [] },
    untils,
    states,
  )

  while expanded_count.val < states.length() {
    let sid = expanded_count.val
    expanded_count.val = sid + 1
    let reqs = states[sid].next_reqs
    gpvw_expand(
      { incoming: [sid], curr: reqs.copy(), old: [], next: [] },
      untils,
      states,
    )
  }

  let n_tab = states.length()
  if n_tab == 0 {
    return {
      num_states: 0,
      init_states: [],
      pos_mask: [],
      neg_mask: [],
      trans: [],
      is_accepting: [],
    }
  }

  // Build GBA adjacency from incoming lists
  let tab_init : Array[Int] = []
  let tab_trans : Array[Array[Int]] = Array::makei(n_tab, fn(_) { [] })
  for dst = 0; dst < n_tab; dst = dst + 1 {
    let inc = states[dst].incoming
    for k = 0; k < inc.length(); k = k + 1 {
      let src = inc[k]
      if src == -1 {
        tab_init.push(dst)
      } else {
        tab_trans[src].push(dst)
      }
    }
  }

  // Degeneralize GBA -> standard NBA with k = max(1, num_acc) layers.
  // State (q, layer): if num_acc == 0, every state is accepting (layer 0).
  // Otherwise, layer r in 0..num_acc-1 advances to (r + 1) % num_acc when q satisfies acc[r];
  // accepting states are those in layer 0 where q satisfies acc[0].
  if num_acc == 0 {
    let pos_mask = Array::makei(n_tab, fn(i) { states[i].pos_mask })
    let neg_mask = Array::makei(n_tab, fn(i) { states[i].neg_mask })
    let is_acc = Array::make(n_tab, true)
    return {
      num_states: n_tab,
      init_states: tab_init,
      pos_mask,
      neg_mask,
      trans: tab_trans,
      is_accepting: is_acc,
    }
  }

  let layers = num_acc
  let total = n_tab * layers
  let pos_mask = Array::make(total, 0)
  let neg_mask = Array::make(total, 0)
  let trans : Array[Array[Int]] = Array::makei(total, fn(_) { [] })
  let is_acc = Array::make(total, false)
  let init_states : Array[Int] = []

  for q = 0; q < n_tab; q = q + 1 {
    for r = 0; r < layers; r = r + 1 {
      let id = q * layers + r
      pos_mask[id] = states[q].pos_mask
      neg_mask[id] = states[q].neg_mask
      let sat_r = (states[q].acc_mask & (1 << r)) != 0
      if r == 0 && sat_r {
        is_acc[id] = true
      }
      let next_r = if sat_r { (r + 1) % layers } else { r }
      let succs = tab_trans[q]
      for j = 0; j < succs.length(); j = j + 1 {
        let q2 = succs[j]
        trans[id].push(q2 * layers + next_r)
      }
    }
  }
  for k = 0; k < tab_init.length(); k = k + 1 {
    init_states.push(tab_init[k] * layers)
  }

  { num_states: total, init_states, pos_mask, neg_mask, trans, is_accepting: is_acc }
}
