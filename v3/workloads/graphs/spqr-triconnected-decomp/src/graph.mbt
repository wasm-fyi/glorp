// ============================================================================
// Multigraph Core Representation, FNV-1a Hashing & Biconnectivity Auditor
// ============================================================================

priv struct RawEdge {
  u : Int
  v : Int
  id : Int
}

priv struct MultiGraph {
  name : String
  n : Int
  edges : Array[RawEdge]
}

priv suberror SpqrInvariantError {
  NotBiconnected(String)
  ReconstructionMismatch(String)
  InvalidSkeleton(String)
  NotTriconnected(String)
  InvalidSpqrTree(String)
  PlanarInvariantFailed(String)
}

fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn fnv_mix_int(h : UInt64, v : Int) -> UInt64 {
  fnv_mix(h, v.to_uint64())
}

fn pair_key(u : Int, v : Int) -> UInt64 {
  let a = if u < v { u } else { v }
  let b = if u < v { v } else { u }
  (a.to_uint64() << 32) | (b.to_uint64() & 0xFFFFFFFFUL)
}

fn MultiGraph::new(name : String, n : Int) -> MultiGraph {
  { name, n, edges: [] }
}

fn MultiGraph::add_edge(self : MultiGraph, u : Int, v : Int) -> Unit {
  if u == v || u < 0 || v < 0 || u >= self.n || v >= self.n {
    return
  }
  let id = self.edges.length()
  self.edges.push({ u, v, id })
}

/// Verifies that the multigraph is connected and vertex-biconnected (no articulation points)
/// using Tarjan's DFS lowlink algorithm.
fn MultiGraph::is_biconnected(self : MultiGraph) -> Bool {
  if self.n < 3 || self.edges.length() < 3 {
    return false
  }
  let adj : Array[Array[(Int, Int)]] = Array::makei(self.n, fn(_) { [] })
  for i = 0; i < self.edges.length(); i = i + 1 {
    let e = self.edges[i]
    adj[e.u].push((e.v, e.id))
    adj[e.v].push((e.u, e.id))
  }

  let disc = Array::make(self.n, 0)
  let low = Array::make(self.n, 0)
  let mut timer = 0
  let mut has_art = false
  let mut root_children = 0

  fn dfs(u : Int, pe : Int) -> Unit {
    timer = timer + 1
    disc[u] = timer
    low[u] = timer
    let nbrs = adj[u]
    for i = 0; i < nbrs.length(); i = i + 1 {
      let (v, eid) = nbrs[i]
      if eid == pe {
        continue
      }
      if disc[v] == 0 {
        if pe == -1 {
          root_children = root_children + 1
        }
        dfs(v, eid)
        if low[v] < low[u] {
          low[u] = low[v]
        }
        if pe != -1 && low[v] >= disc[u] {
          has_art = true
        }
      } else if disc[v] < low[u] {
        low[u] = disc[v]
      }
    }
  }

  dfs(0, -1)
  if timer != self.n {
    return false
  }
  if root_children > 1 || has_art {
    return false
  }
  true
}
