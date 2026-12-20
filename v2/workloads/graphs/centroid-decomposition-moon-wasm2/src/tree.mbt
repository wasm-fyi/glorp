///|
pub struct Edge {
  to : Int
  weight : Int
}

///|
pub struct Tree {
  n : Int
  adj : Array[Array[Edge]]
  depth_hops : Array[Int]
  depth_w : Array[Int]
  log_n : Int
  up : Array[Int] // flat [k * n + u] for binary lifting LCA
}

///|
pub struct Rng {
  mut state : UInt64
}

///|
pub fn Rng::new(seed : UInt64) -> Rng {
  { state: seed }
}

///|
pub fn Rng::next(self : Rng) -> UInt64 {
  self.state = self.state + 0x9e3779b97f4a7c15UL
  let mut z = self.state
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

///|
pub fn Rng::next_int(self : Rng, bound : Int) -> Int {
  (self.next() % bound.to_uint64()).to_int()
}

///|
/// Builds a deterministic weighted tree of size `n` according to `shape_mode`:
/// 0 = preferential-attachment / random tree,
/// 1 = spine caterpillar with branching subtrees,
/// 2 = balanced multi-level branching tree with random perturbations.
pub fn Tree::build(n : Int, shape_mode : Int, rng : Rng) -> Tree {
  let adj : Array[Array[Edge]] = Array::makei(n, fn(_i) { [] })
  for v = 1; v < n; v = v + 1 {
    let p = if shape_mode == 0 {
      if v < 8 {
        rng.next_int(v)
      } else {
        // Mix recent vertices and older hubs for varied degree distribution
        if (rng.next() & 3UL) == 0UL {
          v - 1 - rng.next_int(if v > 16 { 16 } else { v })
        } else {
          rng.next_int(v)
        }
      }
    } else if shape_mode == 1 {
      // Caterpillar spine on first n/4 vertices, branches attached elsewhere
      if v <= n / 4 {
        v - 1
      } else if (rng.next() & 1UL) == 0UL {
        rng.next_int(n / 4)
      } else {
        n / 4 + rng.next_int(v - n / 4)
      }
    } else {
      // Roughly 3-ary tree with occasional deeper chains
      if (rng.next() & 7UL) == 0UL {
        v - 1
      } else {
        (v - 1) / 3
      }
    }
    let w = 1 + rng.next_int(7)
    adj[p].push({ to: v, weight: w })
    adj[v].push({ to: p, weight: w })
  }

  let log_n = 13 // 2^13 = 8192 > n
  let depth_hops = Array::make(n, 0)
  let depth_w = Array::make(n, 0)
  let up = Array::make(log_n * n, 0)

  // Iterative BFS from root 0 to compute depths and level-0 parents
  let q : @deque.Deque[Int] = @deque.from_array([])
  let visited = Array::make(n, false)
  q.push_back(0)
  visited[0] = true
  up[0] = 0

  while !q.is_empty() {
    match q.pop_front() {
      Some(u) => {
        let edges = adj[u]
        for i = 0; i < edges.length(); i = i + 1 {
          let e = edges[i]
          if !visited[e.to] {
            visited[e.to] = true
            depth_hops[e.to] = depth_hops[u] + 1
            depth_w[e.to] = depth_w[u] + e.weight
            up[e.to] = u
            q.push_back(e.to)
          }
        }
      }
      None => break
    }
  }

  // Binary lifting table
  for k = 1; k < log_n; k = k + 1 {
    let prev_base = (k - 1) * n
    let curr_base = k * n
    for u = 0; u < n; u = u + 1 {
      let mid = up[prev_base + u]
      up[curr_base + u] = up[prev_base + mid]
    }
  }

  { n, adj, depth_hops, depth_w, log_n, up }
}

///|
pub fn Tree::lca(self : Tree, a_in : Int, b_in : Int) -> Int {
  let mut a = a_in
  let mut b = b_in
  if self.depth_hops[a] < self.depth_hops[b] {
    let tmp = a
    a = b
    b = tmp
  }
  let diff = self.depth_hops[a] - self.depth_hops[b]
  for k = 0; k < self.log_n; k = k + 1 {
    if ((diff >> k) & 1) != 0 {
      a = self.up[k * self.n + a]
    }
  }
  if a == b {
    return a
  }
  for k = self.log_n - 1; k >= 0; k = k - 1 {
    let pa = self.up[k * self.n + a]
    let pb = self.up[k * self.n + b]
    if pa != pb {
      a = pa
      b = pb
    }
  }
  self.up[a]
}

///|
pub fn Tree::dist_weighted(self : Tree, u : Int, v : Int) -> Int {
  let l = self.lca(u, v)
  self.depth_w[u] + self.depth_w[v] - 2 * self.depth_w[l]
}
