// ============================================================================
// Directed / Undirected Labeled Graph & Structural Mapping Verifier
// ============================================================================

priv struct LabeledEdge {
  to : Int
  elabel : Int
}

priv struct LabeledGraph {
  n : Int
  directed : Bool
  node_labels : Array[Int]
  out_adj : Array[Array[LabeledEdge]]
  in_adj : Array[Array[LabeledEdge]]
  edge_mat : Array[Int] // -1 if no edge, else edge label (>= 0)
}

fn LabeledGraph::new(
  n : Int,
  directed : Bool,
  node_labels : Array[Int],
) -> LabeledGraph {
  let out_adj : Array[Array[LabeledEdge]] = Array::makei(n, fn(_) { [] })
  let in_adj : Array[Array[LabeledEdge]] = Array::makei(n, fn(_) { [] })
  let edge_mat = Array::make(n * n, -1)
  { n, directed, node_labels, out_adj, in_adj, edge_mat }
}

fn LabeledGraph::add_edge(
  self : LabeledGraph,
  u : Int,
  v : Int,
  elabel : Int,
) -> Unit {
  if u < 0 || v < 0 || u >= self.n || v >= self.n || u == v {
    return
  }
  let idx = u * self.n + v
  if self.edge_mat[idx] == -1 {
    self.edge_mat[idx] = elabel
    self.out_adj[u].push({ to: v, elabel })
    self.in_adj[v].push({ to: u, elabel })
  }
  if !self.directed {
    let ridx = v * self.n + u
    if self.edge_mat[ridx] == -1 {
      self.edge_mat[ridx] = elabel
      self.out_adj[v].push({ to: u, elabel })
      self.in_adj[u].push({ to: v, elabel })
    }
  }
}

fn LabeledGraph::get_edge(self : LabeledGraph, u : Int, v : Int) -> Int {
  self.edge_mat[u * self.n + v]
}

fn verify_mapping(
  pattern : LabeledGraph,
  target : LabeledGraph,
  mapping : Array[Int],
  induced : Bool,
) -> Bool {
  if mapping.length() != pattern.n {
    return false
  }
  // Check bijection onto distinct vertices of target and node label equality
  let used : @hashset.HashSet[Int] = @hashset.HashSet([], capacity=pattern.n * 2)
  for u = 0; u < pattern.n; u = u + 1 {
    let v = mapping[u]
    if v < 0 || v >= target.n {
      return false
    }
    if used.contains(v) {
      return false
    }
    used.insert(v)
    if pattern.node_labels[u] != target.node_labels[v] {
      return false
    }
  }
  // Check edge preservation (and absence of extra edges if induced)
  for u1 = 0; u1 < pattern.n; u1 = u1 + 1 {
    let v1 = mapping[u1]
    for u2 = 0; u2 < pattern.n; u2 = u2 + 1 {
      if u1 == u2 {
        continue
      }
      let v2 = mapping[u2]
      let pe = pattern.get_edge(u1, u2)
      let te = target.get_edge(v1, v2)
      if pe != -1 {
        if te != pe {
          return false
        }
      } else if induced && te != -1 {
        return false
      }
    }
  }
  true
}
