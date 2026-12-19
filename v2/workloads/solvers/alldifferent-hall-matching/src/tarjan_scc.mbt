pub struct ReginWorkspace {
  max_nodes : Int
  // Nodes 0 .. k-1 are variables, k .. k+n_vals-1 are values
  adj_head : FixedArray[Int]
  adj_to : FixedArray[Int]
  adj_next : FixedArray[Int]
  mut edge_count : Int
  free_reach : FixedArray[Bool]
  bfs_queue : @deque.Deque[Int]
  dfn : FixedArray[Int]
  low : FixedArray[Int]
  in_stack : FixedArray[Bool]
  scc_id : FixedArray[Int]
  tarjan_stack : FixedArray[Int]
  mut tarjan_top : Int
  mut timer : Int
  mut scc_count : Int
}

pub fn ReginWorkspace::new(max_nodes : Int, max_edges : Int) -> ReginWorkspace {
  {
    max_nodes,
    adj_head: FixedArray::make(max_nodes, -1),
    adj_to: FixedArray::make(max_edges, 0),
    adj_next: FixedArray::make(max_edges, -1),
    edge_count: 0,
    free_reach: FixedArray::make(max_nodes, false),
    bfs_queue: @deque.new(),
    dfn: FixedArray::make(max_nodes, 0),
    low: FixedArray::make(max_nodes, 0),
    in_stack: FixedArray::make(max_nodes, false),
    scc_id: FixedArray::make(max_nodes, -1),
    tarjan_stack: FixedArray::make(max_nodes, 0),
    tarjan_top: 0,
    timer: 0,
    scc_count: 0,
  }
}

fn add_dir_edge(rws : ReginWorkspace, u : Int, v : Int) -> Unit {
  let e = rws.edge_count
  if e < rws.adj_to.length() {
    rws.adj_to[e] = v
    rws.adj_next[e] = rws.adj_head[u]
    rws.adj_head[u] = e
    rws.edge_count = e + 1
  }
}

fn tarjan_dfs(rws : ReginWorkspace, u : Int) -> Unit {
  rws.timer = rws.timer + 1
  rws.dfn[u] = rws.timer
  rws.low[u] = rws.timer
  rws.tarjan_stack[rws.tarjan_top] = u
  rws.tarjan_top = rws.tarjan_top + 1
  rws.in_stack[u] = true

  let mut e = rws.adj_head[u]
  while e != -1 {
    let v = rws.adj_to[e]
    if rws.dfn[v] == 0 {
      tarjan_dfs(rws, v)
      if rws.low[v] < rws.low[u] {
        rws.low[u] = rws.low[v]
      }
    } else if rws.in_stack[v] && rws.dfn[v] < rws.low[u] {
      rws.low[u] = rws.dfn[v]
    }
    e = rws.adj_next[e]
  }

  if rws.low[u] == rws.dfn[u] {
    let cid = rws.scc_count
    rws.scc_count = cid + 1
    while true {
      rws.tarjan_top = rws.tarjan_top - 1
      let w = rws.tarjan_stack[rws.tarjan_top]
      rws.in_stack[w] = false
      rws.scc_id[w] = cid
      if w == u {
        break
      }
    }
  }
}

/// Regin (1994) AllDifferent GAC propagator:
/// 1. Compute max matching via Hopcroft-Karp; fail if < k.
/// 2. Build oriented residual graph:
///    - Matched edge (x, v): x -> v
///    - Unmatched edge (x, v): v -> x
/// 3. BFS from free (unmatched) values to mark reachable vertices.
/// 4. Tarjan SCC on residual graph.
/// 5. Prune unmatched (x, v) if scc[x] != scc[v] && !free_reach[v].
/// Returns: (ok, changed, pruned_count)
pub fn regin_propagate(
  mws : MatchingWorkspace,
  rws : ReginWorkspace,
  vars : Array[Int],
  doms : Array[Domain],
  n_vals : Int,
  stats : SolverStats,
) -> (Bool, Bool, Int) {
  let k = vars.length()
  if k == 0 {
    return (true, false, 0)
  }

  stats.hk_calls = stats.hk_calls + 1
  let m = hopcroft_karp(mws, vars, doms, n_vals)
  if m < k {
    return (false, false, 0)
  }

  let total_nodes = k + n_vals
  rws.edge_count = 0
  rws.timer = 0
  rws.tarjan_top = 0
  rws.scc_count = 0
  rws.bfs_queue.clear()

  for i = 0; i < total_nodes; i = i + 1 {
    rws.adj_head[i] = -1
    rws.free_reach[i] = false
    rws.dfn[i] = 0
    rws.low[i] = 0
    rws.in_stack[i] = false
    rws.scc_id[i] = -1
  }

  // Build directed residual graph
  for u = 0; u < k; u = u + 1 {
    let mv = mws.match_var[u]
    add_dir_edge(rws, u, k + mv)
    let dom = doms[vars[u]]

    let mut w_lo = dom.lo
    while w_lo != 0UL {
      let v = w_lo.ctz()
      w_lo = w_lo & (w_lo - 1UL)
      if v < n_vals && v != mv {
        add_dir_edge(rws, k + v, u)
      }
    }
    let mut w_hi = dom.hi
    while w_hi != 0UL {
      let v = 64 + w_hi.ctz()
      w_hi = w_hi & (w_hi - 1UL)
      if v < n_vals && v != mv {
        add_dir_edge(rws, k + v, u)
      }
    }
  }

  // BFS from unmatched (free) values
  for v = 0; v < n_vals; v = v + 1 {
    if mws.match_val[v] == -1 {
      let vn = k + v
      rws.free_reach[vn] = true
      rws.bfs_queue.push_back(vn)
    }
  }
  while !rws.bfs_queue.is_empty() {
    let cur = rws.bfs_queue.pop_front().unwrap()
    let mut e = rws.adj_head[cur]
    while e != -1 {
      let nxt = rws.adj_to[e]
      if !rws.free_reach[nxt] {
        rws.free_reach[nxt] = true
        rws.bfs_queue.push_back(nxt)
      }
      e = rws.adj_next[e]
    }
  }

  // Tarjan SCC
  stats.scc_calls = stats.scc_calls + 1
  for i = 0; i < total_nodes; i = i + 1 {
    if rws.dfn[i] == 0 {
      tarjan_dfs(rws, i)
    }
  }
  if rws.scc_count > stats.max_scc_count {
    stats.max_scc_count = rws.scc_count
  }

  // Prune edges outside SCCs and unreachable from free values
  let mut changed = false
  let mut pruned = 0
  for u = 0; u < k; u = u + 1 {
    let mv = mws.match_var[u]
    let var_idx = vars[u]
    let dom = doms[var_idx]
    let scc_u = rws.scc_id[u]

    let mut w_lo = dom.lo
    while w_lo != 0UL {
      let v = w_lo.ctz()
      w_lo = w_lo & (w_lo - 1UL)
      if v < n_vals && v != mv {
        let vn = k + v
        if rws.scc_id[vn] != scc_u && !rws.free_reach[vn] {
          if dom.remove(v) {
            changed = true
            pruned = pruned + 1
          }
        }
      }
    }
    let mut w_hi = dom.hi
    while w_hi != 0UL {
      let v = 64 + w_hi.ctz()
      w_hi = w_hi & (w_hi - 1UL)
      if v < n_vals && v != mv {
        let vn = k + v
        if rws.scc_id[vn] != scc_u && !rws.free_reach[vn] {
          if dom.remove(v) {
            changed = true
            pruned = pruned + 1
          }
        }
      }
    }
    if dom.size == 0 {
      stats.pruned_edges = stats.pruned_edges + pruned
      return (false, changed, pruned)
    }
  }

  stats.pruned_edges = stats.pruned_edges + pruned
  (true, changed, pruned)
}
