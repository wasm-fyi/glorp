// Hopcroft O(n log n) DFA minimization, boolean product construction, emptiness & equivalence

fn prune_unreachable(dfa : Dfa) -> Dfa {
  let n = dfa.num_states
  let map = Array::make(n, -1)
  let order : Array[Int] = []
  let q : @deque.Deque[Int] = @deque.Deque([])
  map[dfa.init] = 0
  order.push(dfa.init)
  q.push_back(dfa.init)

  while !q.is_empty() {
    let u = q.pop_front().unwrap()
    for sym = 0; sym < alpha_size; sym = sym + 1 {
      let v = dfa.trans[u][sym]
      if map[v] < 0 {
        map[v] = order.length()
        order.push(v)
        q.push_back(v)
      }
    }
  }

  let m = order.length()
  let trans = Array::makei(m, fn(i) {
    let old_u = order[i]
    Array::makei(alpha_size, fn(sym) { map[dfa.trans[old_u][sym]] })
  })
  let accepting = Array::makei(m, fn(i) { dfa.accepting[order[i]] })
  { num_states: m, init: 0, trans, accepting }
}

fn minimize_dfa_hopcroft(raw_dfa : Dfa) -> (Dfa, Int) {
  let dfa = prune_unreachable(raw_dfa)
  let n = dfa.num_states
  if n <= 1 {
    return (dfa, 0)
  }

  // Initial partition: [accepting], [non-accepting]
  let acc_block : Array[Int] = []
  let non_block : Array[Int] = []
  for s = 0; s < n; s = s + 1 {
    if dfa.accepting[s] {
      acc_block.push(s)
    } else {
      non_block.push(s)
    }
  }

  if acc_block.length() == 0 || non_block.length() == 0 {
    // All states equivalent -> 1-state minimal DFA
    let is_acc = acc_block.length() > 0
    let tr = Array::make(alpha_size, 0)
    return ({ num_states: 1, init: 0, trans: [tr], accepting: [is_acc] }, 0)
  }

  // Build inverse transition table: inv[sym][dst] -> list of srcs
  let inv : Array[Array[Array[Int]]] = Array::makei(alpha_size, fn(_) {
    Array::makei(n, fn(_) { [] })
  })
  for src = 0; src < n; src = src + 1 {
    for sym = 0; sym < alpha_size; sym = sym + 1 {
      let dst = dfa.trans[src][sym]
      inv[sym][dst].push(src)
    }
  }

  let blocks : Array[Array[Int]] = [acc_block, non_block]
  let state_to_block = Array::make(n, 0)
  for i = 0; i < acc_block.length(); i = i + 1 {
    state_to_block[acc_block[i]] = 0
  }
  for i = 0; i < non_block.length(); i = i + 1 {
    state_to_block[non_block[i]] = 1
  }

  let in_worklist : Array[Bool] = [false, false]
  let worklist : @deque.Deque[Int] = @deque.Deque([])
  let init_w = if acc_block.length() <= non_block.length() { 0 } else { 1 }
  in_worklist[init_w] = true
  worklist.push_back(init_w)

  let mut split_count = 0
  let in_x = Array::make(n, false)

  while !worklist.is_empty() {
    let cid = worklist.pop_front().unwrap()
    in_worklist[cid] = false
    let c_states = blocks[cid].copy()

    for sym = 0; sym < alpha_size; sym = sym + 1 {
      // Collect X = union_{q in C} inv[sym][q]
      let x_list : Array[Int] = []
      let touched_blocks : Array[Int] = []
      for i = 0; i < c_states.length(); i = i + 1 {
        let preds = inv[sym][c_states[i]]
        for j = 0; j < preds.length(); j = j + 1 {
          let p = preds[j]
          if !in_x[p] {
            in_x[p] = true
            x_list.push(p)
            let b = state_to_block[p]
            if !touched_blocks.contains(b) {
              touched_blocks.push(b)
            }
          }
        }
      }

      if x_list.length() == 0 {
        continue
      }

      // Split each touched block Y into (Y & X, Y \ X)
      for bi = 0; bi < touched_blocks.length(); bi = bi + 1 {
        let bid = touched_blocks[bi]
        let y_states = blocks[bid]
        let y1 : Array[Int] = []
        let y2 : Array[Int] = []
        for k = 0; k < y_states.length(); k = k + 1 {
          let s = y_states[k]
          if in_x[s] {
            y1.push(s)
          } else {
            y2.push(s)
          }
        }
        if y1.length() > 0 && y2.length() > 0 {
          split_count = split_count + 1
          let new_bid = blocks.length()
          // Keep larger or first in `bid`, put other in `new_bid`
          let (keep, moved) = if y1.length() <= y2.length() {
            (y2, y1)
          } else {
            (y1, y2)
          }
          blocks[bid] = keep
          blocks.push(moved)
          in_worklist.push(false)
          for k = 0; k < moved.length(); k = k + 1 {
            state_to_block[moved[k]] = new_bid
          }
          if in_worklist[bid] {
            in_worklist[new_bid] = true
            worklist.push_back(new_bid)
          } else {
            in_worklist[new_bid] = true
            worklist.push_back(new_bid)
          }
        }
      }

      for i = 0; i < x_list.length(); i = i + 1 {
        in_x[x_list[i]] = false
      }
    }
  }

  let nb = blocks.length()
  let q_init = state_to_block[dfa.init]
  let q_trans = Array::makei(nb, fn(b) {
    let rep = blocks[b][0]
    Array::makei(alpha_size, fn(sym) { state_to_block[dfa.trans[rep][sym]] })
  })
  let q_acc = Array::makei(nb, fn(b) { dfa.accepting[blocks[b][0]] })

  // Canonical BFS ordering so isomorphic minimal DFAs are identical
  (prune_unreachable({ num_states: nb, init: q_init, trans: q_trans, accepting: q_acc }), split_count)
}

fn dfa_complement(dfa : Dfa) -> Dfa {
  let acc = Array::makei(dfa.num_states, fn(i) { !dfa.accepting[i] })
  { ..dfa, accepting: acc }
}

// Product construction: mode 0 = intersect, mode 1 = union, mode 2 = symmetric diff (XOR)
fn dfa_product(a : Dfa, b : Dfa, mode : Int) -> Dfa {
  let nb = b.num_states
  let start_pair = a.init * nb + b.init
  let pair_to_id : @hashmap.HashMap[Int, Int] = @hashmap.HashMap([])
  let pairs : Array[Int] = [start_pair]
  pair_to_id.set(start_pair, 0)

  let trans : Array[Array[Int]] = []
  let accepting : Array[Bool] = []
  let q : @deque.Deque[Int] = @deque.Deque([])
  q.push_back(0)

  while !q.is_empty() {
    let id = q.pop_front().unwrap()
    let p = pairs[id]
    let sa = p / nb
    let sb = p % nb
    while accepting.length() <= id {
      accepting.push(false)
      trans.push(Array::make(alpha_size, 0))
    }
    let aa = a.accepting[sa]
    let ab = b.accepting[sb]
    accepting[id] = match mode {
      0 => aa && ab
      1 => aa || ab
      _ => aa != ab
    }

    for sym = 0; sym < alpha_size; sym = sym + 1 {
      let na = a.trans[sa][sym]
      let nb_s = b.trans[sb][sym]
      let np = na * nb + nb_s
      let dst = match pair_to_id.get(np) {
        Some(x) => x
        None => {
          let x = pairs.length()
          pair_to_id.set(np, x)
          pairs.push(np)
          q.push_back(x)
          x
        }
      }
      trans[id][sym] = dst
    }
  }

  { num_states: pairs.length(), init: 0, trans, accepting }
}

// BFS shortest accepted string length (-1 if language is empty)
fn dfa_shortest_accepted_len(dfa : Dfa) -> Int {
  let dist = Array::make(dfa.num_states, -1)
  let q : @deque.Deque[Int] = @deque.Deque([])
  dist[dfa.init] = 0
  q.push_back(dfa.init)
  while !q.is_empty() {
    let u = q.pop_front().unwrap()
    if dfa.accepting[u] {
      return dist[u]
    }
    for sym = 0; sym < alpha_size; sym = sym + 1 {
      let v = dfa.trans[u][sym]
      if dist[v] < 0 {
        dist[v] = dist[u] + 1
        q.push_back(v)
      }
    }
  }
  -1
}

fn dfa_are_equivalent(a : Dfa, b : Dfa) -> (Bool, Int) {
  let symdiff = dfa_product(a, b, 2)
  let wlen = dfa_shortest_accepted_len(symdiff)
  (wlen < 0, wlen)
}
