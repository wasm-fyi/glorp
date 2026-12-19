// Independent BFS Forest Oracle using moonbitlang/core/deque + hashmap
// Verifies link, cut, connectivity, and exact path-sum / path-max / path-xor / path-len.

struct ForestOracle {
  n : Int
  vals : Array[Int64]
  adj : Array[@hashmap.HashMap[Int, Bool]]
}

fn ForestOracle::new(n : Int, init_vals : Array[Int64]) -> ForestOracle {
  let adj : Array[@hashmap.HashMap[Int, Bool]] = Array::new(capacity=n)
  let vals : Array[Int64] = Array::new(capacity=n)
  for i = 0; i < n; i = i + 1 {
    adj.push(@hashmap.new(capacity=4))
    vals.push(init_vals[i])
  }
  { n, vals, adj }
}

fn ForestOracle::has_edge(self : ForestOracle, u : Int, v : Int) -> Bool {
  self.adj[u].contains(v)
}

fn ForestOracle::connected(self : ForestOracle, u : Int, v : Int) -> Bool {
  if u == v {
    return true
  }
  let vis : Array[Bool] = Array::make(self.n, false)
  let q : @deque.Deque[Int] = @deque.new(capacity=16)
  vis[u] = true
  q.push_back(u)
  while !q.is_empty() {
    let cur = q.pop_front().unwrap()
    if cur == v {
      return true
    }
    self.adj[cur].each(fn(nb, _ok) {
      if !vis[nb] {
        vis[nb] = true
        q.push_back(nb)
      }
    })
  }
  false
}

fn ForestOracle::link(self : ForestOracle, u : Int, v : Int) -> Bool {
  if u == v || self.connected(u, v) {
    return false
  }
  self.adj[u].set(v, true)
  self.adj[v].set(u, true)
  true
}

fn ForestOracle::cut(self : ForestOracle, u : Int, v : Int) -> Bool {
  if !self.has_edge(u, v) {
    return false
  }
  self.adj[u].remove(v)
  self.adj[v].remove(u)
  true
}

fn ForestOracle::set_val(self : ForestOracle, u : Int, w : Int64) -> Unit {
  self.vals[u] = w
}

fn ForestOracle::query_path(self : ForestOracle, u : Int, v : Int) -> PathStats {
  let parent : Array[Int] = Array::make(self.n, -1)
  let vis : Array[Bool] = Array::make(self.n, false)
  let q : @deque.Deque[Int] = @deque.new(capacity=32)
  vis[u] = true
  q.push_back(u)
  while !q.is_empty() {
    let cur = q.pop_front().unwrap()
    if cur == v {
      break
    }
    self.adj[cur].each(fn(nb, _ok) {
      if !vis[nb] {
        vis[nb] = true
        parent[nb] = cur
        q.push_back(nb)
      }
    })
  }
  if !vis[v] {
    abort("ForestOracle::query_path called on disconnected vertices")
  }
  let mut sum = 0L
  let mut xor_v = 0L
  let mut max_v = -9223372036854775807L
  let mut max_id = -1
  let mut len = 0
  let mut cur = v
  while cur != -1 {
    let w = self.vals[cur]
    sum = sum + w
    xor_v = xor_v ^ w
    len = len + 1
    if w > max_v || (w == max_v && cur > max_id) {
      max_v = w
      max_id = cur
    }
    cur = parent[cur]
  }
  { sum, max_v, xor_v, max_id, len }
}
