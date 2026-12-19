pub struct SccWorkspace {
  dfn : FixedArray[Int]
  low : FixedArray[Int]
  in_stack : FixedArray[Bool]
  stack : FixedArray[Int]
  scc_id : FixedArray[Int]
  mut top : Int
  mut timer : Int
  mut scc_count : Int
  bfs_vis : FixedArray[Bool]
  queue : @deque.Deque[Int]
}

pub fn SccWorkspace::new(max_n : Int) -> SccWorkspace {
  {
    dfn: FixedArray::make(max_n, 0),
    low: FixedArray::make(max_n, 0),
    in_stack: FixedArray::make(max_n, false),
    stack: FixedArray::make(max_n, 0),
    scc_id: FixedArray::make(max_n, -1),
    top: 0,
    timer: 0,
    scc_count: 0,
    bfs_vis: FixedArray::make(max_n, false),
    queue: @deque.from_array([]),
  }
}

fn scc_dfs(ws : SccWorkspace, state : CircuitState, u : Int) -> Unit {
  ws.timer = ws.timer + 1
  ws.dfn[u] = ws.timer
  ws.low[u] = ws.timer
  ws.stack[ws.top] = u
  ws.top = ws.top + 1
  ws.in_stack[u] = true

  let mut bits = state.doms[u].bits
  while bits != 0UL {
    let v = bits.ctz()
    bits = bits & (bits - 1UL)
    if ws.dfn[v] == 0 {
      scc_dfs(ws, state, v)
      if ws.low[v] < ws.low[u] {
        ws.low[u] = ws.low[v]
      }
    } else if ws.in_stack[v] && ws.dfn[v] < ws.low[u] {
      ws.low[u] = ws.dfn[v]
    }
  }

  if ws.low[u] == ws.dfn[u] {
    let cid = ws.scc_count
    ws.scc_count = cid + 1
    while true {
      ws.top = ws.top - 1
      let w = ws.stack[ws.top]
      ws.in_stack[w] = false
      ws.scc_id[w] = cid
      if w == u {
        break
      }
    }
  }
}

/// Fix arc u -> v and enforce Hamiltonian subtour elimination via origin/end path trackers
pub fn fix_arc(
  state : CircuitState,
  u : Int,
  v : Int,
  stats : CircuitStats,
) -> (Bool, Bool) {
  let mut changed = false
  if state.fixed_next[u] == v {
    return (true, false)
  }
  if state.fixed_next[u] != -1 || state.fixed_prev[v] != -1 {
    return (false, false)
  }
  if !state.doms[u].contains(v) {
    return (false, false)
  }

  let n = state.n
  if state.doms[u].size > 1 {
    state.doms[u].bits = 1UL << v
    state.doms[u].size = 1
    changed = true
  }
  state.fixed_next[u] = v
  state.fixed_prev[v] = u

  // Remove v from all other nodes' domains (AllDifferent / in-degree <= 1)
  for k = 0; k < n; k = k + 1 {
    if k != u {
      if state.doms[k].remove(v) {
        stats.singleton_prunes = stats.singleton_prunes + 1
        changed = true
        if state.doms[k].size == 0 {
          return (false, changed)
        }
      }
    }
  }

  // Subtour elimination on endpoint trackers
  let orig_u = state.origin[u]
  let end_v = state.end_node[v]
  if orig_u == v {
    // Closing a cycle: only valid if it covers all n nodes
    if state.chain_len[orig_u] < n {
      stats.subtour_prunes = stats.subtour_prunes + 1
      return (false, changed)
    }
  } else {
    let new_len = state.chain_len[orig_u] + state.chain_len[v]
    state.end_node[orig_u] = end_v
    state.origin[end_v] = orig_u
    state.chain_len[orig_u] = new_len
    state.chain_len[end_v] = new_len
    if new_len < n {
      // Forbid closing premature sub-cycle end_v -> orig_u
      if state.doms[end_v].remove(orig_u) {
        stats.subtour_prunes = stats.subtour_prunes + 1
        changed = true
        if state.doms[end_v].size == 0 {
          return (false, changed)
        }
      }
    }
  }
  (true, changed)
}

/// Check single SCC & path-endpoint consistency to fixpoint
pub fn propagate_circuit(
  state : CircuitState,
  ws : SccWorkspace,
  stats : CircuitStats,
) -> Bool {
  let n = state.n
  let mut progress = true
  while progress {
    progress = false

    // 1. Outgoing singletons -> fix_arc + subtour pruning
    for u = 0; u < n; u = u + 1 {
      let sz = state.doms[u].size
      if sz == 0 {
        return false
      }
      if sz == 1 && state.fixed_next[u] == -1 {
        let v = state.doms[u].first()
        let (ok, ch) = fix_arc(state, u, v, stats)
        if !ok {
          return false
        }
        if ch {
          progress = true
        }
      }
    }

    // 2. Incoming degree check for every vertex v
    for v = 0; v < n; v = v + 1 {
      if state.fixed_prev[v] != -1 {
        continue
      }
      let mut in_cnt = 0
      let mut last_u = -1
      for u = 0; u < n; u = u + 1 {
        if state.doms[u].contains(v) {
          in_cnt = in_cnt + 1
          last_u = u
          if in_cnt > 1 {
            break
          }
        }
      }
      if in_cnt == 0 {
        return false
      }
      if in_cnt == 1 {
        stats.indegree_forces = stats.indegree_forces + 1
        let (ok, ch) = fix_arc(state, last_u, v, stats)
        if !ok {
          return false
        }
        if ch {
          progress = true
        }
      }
    }

    // 3. For any open chain start -> ... -> end (len < n), check if end has >= 1 path to start
    //    and prune edges from non-chain vertices into internal chain vertices (already handled by fixed_prev)
  }

  // 4. Tarjan SCC check: candidate digraph must be strongly connected (1 SCC)
  stats.scc_checks = stats.scc_checks + 1
  ws.timer = 0
  ws.top = 0
  ws.scc_count = 0
  for i = 0; i < n; i = i + 1 {
    ws.dfn[i] = 0
    ws.low[i] = 0
    ws.in_stack[i] = false
    ws.scc_id[i] = -1
  }
  for i = 0; i < n; i = i + 1 {
    if ws.dfn[i] == 0 {
      scc_dfs(ws, state, i)
      if ws.scc_count > 1 {
        stats.scc_fails = stats.scc_fails + 1
        return false
      }
    }
  }
  if ws.scc_count != 1 {
    stats.scc_fails = stats.scc_fails + 1
    return false
  }

  // 5. BFS reachability check from node 0 using @deque to double-verify full span
  ws.queue.clear()
  for i = 0; i < n; i = i + 1 {
    ws.bfs_vis[i] = false
  }
  ws.bfs_vis[0] = true
  ws.queue.push_back(0)
  let mut reached = 1
  while !ws.queue.is_empty() {
    let u = ws.queue.pop_front().unwrap()
    let mut bits = state.doms[u].bits
    while bits != 0UL {
      let v = bits.ctz()
      bits = bits & (bits - 1UL)
      if !ws.bfs_vis[v] {
        ws.bfs_vis[v] = true
        reached = reached + 1
        ws.queue.push_back(v)
      }
    }
  }
  if reached < n {
    stats.scc_fails = stats.scc_fails + 1
    return false
  }
  true
}

/// Assignment-style min-outgoing + min-incoming lower bound on tour cost
pub fn circuit_cost_lb(inst : CircuitInstance, state : CircuitState) -> Int {
  let n = state.n
  let mut out_lb = 0
  let mut in_lb = 0
  let row_min = FixedArray::make(n, 0)
  for u = 0; u < n; u = u + 1 {
    let mut best = 100000000
    let mut bits = state.doms[u].bits
    let base = u * n
    while bits != 0UL {
      let v = bits.ctz()
      bits = bits & (bits - 1UL)
      let c = inst.costs[base + v]
      if c < best {
        best = c
      }
    }
    row_min[u] = best
    out_lb = out_lb + best
  }
  // Reduced-cost column minimums
  for v = 0; v < n; v = v + 1 {
    let mut best_red = 100000000
    for u = 0; u < n; u = u + 1 {
      if state.doms[u].contains(v) {
        let rc = inst.costs[u * n + v] - row_min[u]
        if rc < best_red {
          best_red = rc
        }
      }
    }
    in_lb = in_lb + best_red
  }
  out_lb + in_lb
}
