// ============================================================================
// Naive BFS Dynamic Forest Oracle for Exact Cross-Verification
// ============================================================================

priv struct ForestOracle {
  n : Int
  vals : Array[Int64]
  adj : Array[Array[Int]]
  tree_edges : Array[(Int, Int)]
}

fn ForestOracle::new(n : Int, init_vals : Array[Int64]) -> ForestOracle {
  {
    n,
    vals: Array::makei(n, fn(i) { init_vals[i] }),
    adj: Array::makei(n, fn(_) { [] }),
    tree_edges: [],
  }
}

fn ForestOracle::collect_component(
  self : ForestOracle,
  start : Int,
  blocked_u : Int,
  blocked_v : Int,
) -> Array[Int] {
  let visited = Array::make(self.n, false)
  let q : @deque.Deque[Int] = @deque.Deque::new()
  let comp : Array[Int] = []
  visited[start] = true
  q.push_back(start)
  while !q.is_empty() {
    match q.pop_front() {
      Some(u) => {
        comp.push(u)
        let nbrs = self.adj[u]
        for i = 0; i < nbrs.length(); i = i + 1 {
          let v = nbrs[i]
          if (u == blocked_u && v == blocked_v) ||
            (u == blocked_v && v == blocked_u) {
            continue
          }
          if !visited[v] {
            visited[v] = true
            q.push_back(v)
          }
        }
      }
      None => break
    }
  }
  comp
}

fn ForestOracle::connected(self : ForestOracle, u : Int, v : Int) -> Bool {
  let comp = self.collect_component(u, -1, -1)
  for i = 0; i < comp.length(); i = i + 1 {
    if comp[i] == v {
      return true
    }
  }
  false
}

fn ForestOracle::link(self : ForestOracle, u : Int, v : Int) -> Bool {
  if u == v || self.connected(u, v) {
    return false
  }
  self.adj[u].push(v)
  self.adj[v].push(u)
  self.tree_edges.push((u, v))
  true
}

fn remove_nbr(arr : Array[Int], target : Int) -> Unit {
  for i = 0; i < arr.length(); i = i + 1 {
    if arr[i] == target {
      let last = arr.pop()
      match last {
        Some(lv) =>
          if i < arr.length() {
            arr[i] = lv
          }
        None => ()
      }
      return
    }
  }
}

fn ForestOracle::cut(self : ForestOracle, u : Int, v : Int) -> Bool {
  let mut found = -1
  for i = 0; i < self.tree_edges.length(); i = i + 1 {
    let (a, b) = self.tree_edges[i]
    if (a == u && b == v) || (a == v && b == u) {
      found = i
      break
    }
  }
  if found == -1 {
    return false
  }
  remove_nbr(self.adj[u], v)
  remove_nbr(self.adj[v], u)
  let last = self.tree_edges.pop()
  match last {
    Some(le) =>
      if found < self.tree_edges.length() {
        self.tree_edges[found] = le
      }
    None => ()
  }
  true
}

fn ForestOracle::add_vertex(
  self : ForestOracle,
  u : Int,
  delta : Int64,
) -> Unit {
  self.vals[u] = self.vals[u] + delta
}

fn ForestOracle::add_component(
  self : ForestOracle,
  u : Int,
  delta : Int64,
) -> Unit {
  let comp = self.collect_component(u, -1, -1)
  for i = 0; i < comp.length(); i = i + 1 {
    self.vals[comp[i]] = self.vals[comp[i]] + delta
  }
}

fn ForestOracle::add_subtree(
  self : ForestOracle,
  u : Int,
  p : Int,
  delta : Int64,
) -> Unit {
  let comp = self.collect_component(u, u, p)
  for i = 0; i < comp.length(); i = i + 1 {
    self.vals[comp[i]] = self.vals[comp[i]] + delta
  }
}

fn stats_of_comp(vals : Array[Int64], comp : Array[Int]) -> CompStats {
  let mut sum = 0L
  let mut mn = inf_i64
  let mut mx = neg_inf_i64
  for i = 0; i < comp.length(); i = i + 1 {
    let v = vals[comp[i]]
    sum = sum + v
    if v < mn {
      mn = v
    }
    if v > mx {
      mx = v
    }
  }
  { vcount: comp.length(), sum, min_val: mn, max_val: mx }
}

fn ForestOracle::query_component(self : ForestOracle, u : Int) -> CompStats {
  stats_of_comp(self.vals, self.collect_component(u, -1, -1))
}

fn ForestOracle::query_subtree(
  self : ForestOracle,
  u : Int,
  p : Int,
) -> CompStats {
  stats_of_comp(self.vals, self.collect_component(u, u, p))
}
