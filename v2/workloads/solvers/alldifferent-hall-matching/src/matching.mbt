pub struct MatchingWorkspace {
  max_vars : Int
  max_vals : Int
  match_var : FixedArray[Int] // local_var_idx -> val_idx (-1 if unmatched)
  match_val : FixedArray[Int] // val_idx -> local_var_idx (-1 if unmatched)
  dist : FixedArray[Int]
  queue : @deque.Deque[Int]
}

pub fn MatchingWorkspace::new(max_vars : Int, max_vals : Int) -> MatchingWorkspace {
  {
    max_vars,
    max_vals,
    match_var: FixedArray::make(max_vars, -1),
    match_val: FixedArray::make(max_vals, -1),
    dist: FixedArray::make(max_vars, -1),
    queue: @deque.new(),
  }
}

fn bfs_layers(
  ws : MatchingWorkspace,
  vars : Array[Int],
  doms : Array[Domain],
  n_vals : Int,
) -> Bool {
  let k = vars.length()
  ws.queue.clear()
  let mut found_free = false

  for u = 0; u < k; u = u + 1 {
    if ws.match_var[u] == -1 {
      ws.dist[u] = 0
      ws.queue.push_back(u)
    } else {
      ws.dist[u] = -1
    }
  }

  while !ws.queue.is_empty() {
    let u = ws.queue.pop_front().unwrap()
    let du = ws.dist[u]
    let dom = doms[vars[u]]
    let mut w_lo = dom.lo
    while w_lo != 0UL {
      let v = w_lo.ctz()
      w_lo = w_lo & (w_lo - 1UL)
      if v < n_vals {
        let mu = ws.match_val[v]
        if mu == -1 {
          found_free = true
        } else if ws.dist[mu] == -1 {
          ws.dist[mu] = du + 1
          ws.queue.push_back(mu)
        }
      }
    }
    let mut w_hi = dom.hi
    while w_hi != 0UL {
      let v = 64 + w_hi.ctz()
      w_hi = w_hi & (w_hi - 1UL)
      if v < n_vals {
        let mu = ws.match_val[v]
        if mu == -1 {
          found_free = true
        } else if ws.dist[mu] == -1 {
          ws.dist[mu] = du + 1
          ws.queue.push_back(mu)
        }
      }
    }
  }
  found_free
}

fn dfs_augment(
  ws : MatchingWorkspace,
  u : Int,
  vars : Array[Int],
  doms : Array[Domain],
  n_vals : Int,
) -> Bool {
  let du = ws.dist[u]
  let dom = doms[vars[u]]

  let mut w_lo = dom.lo
  while w_lo != 0UL {
    let v = w_lo.ctz()
    w_lo = w_lo & (w_lo - 1UL)
    if v < n_vals {
      let mu = ws.match_val[v]
      if mu == -1 || (ws.dist[mu] == du + 1 && dfs_augment(ws, mu, vars, doms, n_vals)) {
        ws.match_var[u] = v
        ws.match_val[v] = u
        return true
      }
    }
  }

  let mut w_hi = dom.hi
  while w_hi != 0UL {
    let v = 64 + w_hi.ctz()
    w_hi = w_hi & (w_hi - 1UL)
    if v < n_vals {
      let mu = ws.match_val[v]
      if mu == -1 || (ws.dist[mu] == du + 1 && dfs_augment(ws, mu, vars, doms, n_vals)) {
        ws.match_var[u] = v
        ws.match_val[v] = u
        return true
      }
    }
  }

  ws.dist[u] = -1
  false
}

/// Hopcroft-Karp maximum bipartite matching for an AllDifferent constraint
pub fn hopcroft_karp(
  ws : MatchingWorkspace,
  vars : Array[Int],
  doms : Array[Domain],
  n_vals : Int,
) -> Int {
  let k = vars.length()
  for u = 0; u < k; u = u + 1 {
    ws.match_var[u] = -1
  }
  for v = 0; v < n_vals; v = v + 1 {
    ws.match_val[v] = -1
  }

  let mut matching = 0
  // Greedy initial matching pass for singletons and easy edges
  for u = 0; u < k; u = u + 1 {
    let dom = doms[vars[u]]
    let mut w_lo = dom.lo
    let mut matched = false
    while w_lo != 0UL {
      let v = w_lo.ctz()
      w_lo = w_lo & (w_lo - 1UL)
      if v < n_vals && ws.match_val[v] == -1 {
        ws.match_var[u] = v
        ws.match_val[v] = u
        matching = matching + 1
        matched = true
        break
      }
    }
    if !matched {
      let mut w_hi = dom.hi
      while w_hi != 0UL {
        let v = 64 + w_hi.ctz()
        w_hi = w_hi & (w_hi - 1UL)
        if v < n_vals && ws.match_val[v] == -1 {
          ws.match_var[u] = v
          ws.match_val[v] = u
          matching = matching + 1
          break
        }
      }
    }
  }

  while matching < k && bfs_layers(ws, vars, doms, n_vals) {
    for u = 0; u < k; u = u + 1 {
      if ws.match_var[u] == -1 {
        if dfs_augment(ws, u, vars, doms, n_vals) {
          matching = matching + 1
        }
      }
    }
  }
  matching
}
