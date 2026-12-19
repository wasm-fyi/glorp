// ============================================================================
// Simple Undirected Graph & FNV-1a Hashing Utilities
// ============================================================================

priv struct SimpleGraph {
  name : String
  n : Int
  adj : Array[Array[Int]]
  edge_count : Int
  expect_chordal : Bool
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

priv struct GraphBuilder {
  name : String
  n : Int
  expect_chordal : Bool
  seen : @hashmap.HashMap[UInt64, Bool]
  adj : Array[Array[Int]]
  mut edge_count : Int
}

fn GraphBuilder::new(
  name : String,
  n : Int,
  expect_chordal : Bool,
) -> GraphBuilder {
  {
    name,
    n,
    expect_chordal,
    seen: @hashmap.new(),
    adj: Array::makei(n, fn(_) { [] }),
    edge_count: 0,
  }
}

fn GraphBuilder::add_edge(self : GraphBuilder, u : Int, v : Int) -> Unit {
  if u == v || u < 0 || v < 0 || u >= self.n || v >= self.n {
    return
  }
  let k = pair_key(u, v)
  if self.seen.contains(k) {
    return
  }
  self.seen.set(k, true)
  self.adj[u].push(v)
  self.adj[v].push(u)
  self.edge_count = self.edge_count + 1
}

fn GraphBuilder::add_clique(self : GraphBuilder, verts : Array[Int]) -> Unit {
  for i = 0; i < verts.length(); i = i + 1 {
    for j = i + 1; j < verts.length(); j = j + 1 {
      self.add_edge(verts[i], verts[j])
    }
  }
}

fn GraphBuilder::build(self : GraphBuilder) -> SimpleGraph {
  {
    name: self.name,
    n: self.n,
    adj: self.adj,
    edge_count: self.edge_count,
    expect_chordal: self.expect_chordal,
  }
}

/// Checks connectivity & counts connected components via `@deque.Deque` BFS.
fn count_components(g : SimpleGraph) -> Int {
  let visited = Array::make(g.n, false)
  let q : @deque.Deque[Int] = @deque.new()
  let mut comps = 0
  for s = 0; s < g.n; s = s + 1 {
    if visited[s] {
      continue
    }
    comps = comps + 1
    visited[s] = true
    q.push_back(s)
    while !q.is_empty() {
      match q.pop_front() {
        Some(u) => {
          let nbrs = g.adj[u]
          for i = 0; i < nbrs.length(); i = i + 1 {
            let v = nbrs[i]
            if !visited[v] {
              visited[v] = true
              q.push_back(v)
            }
          }
        }
        None => break
      }
    }
  }
  comps
}
