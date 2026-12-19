// ============================================================================
// Treap-Backed Euler Tour Tree (ETT) for Dynamic Forests
// ============================================================================

priv struct CompStats {
  vcount : Int
  sum : Int64
  min_val : Int64
  max_val : Int64
}

priv struct EulerTourTree {
  n : Int
  mut rng : UInt64
  mut next_id : Int
  self_nodes : Array[TreapNode]
  edges : @hashmap.HashMap[UInt64, (TreapNode, TreapNode)]
  mut link_count : Int
  mut cut_count : Int
}

fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn fnv_mix_int(h : UInt64, v : Int) -> UInt64 {
  fnv_mix(h, v.to_uint64())
}

fn edge_pair_key(u : Int, v : Int) -> UInt64 {
  let a = if u < v { u } else { v }
  let b = if u < v { v } else { u }
  (a.to_uint64() << 32) | (b.to_uint64() & 0xFFFFFFFFUL)
}

fn EulerTourTree::next_prio(self : EulerTourTree) -> UInt64 {
  self.rng = self.rng + 0x9e3779b97f4a7c15UL
  let mut z = self.rng
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn EulerTourTree::new(
  n : Int,
  init_vals : Array[Int64],
  seed : UInt64,
) -> EulerTourTree {
  let ett : EulerTourTree = {
    n,
    rng: seed,
    next_id: 0,
    self_nodes: [],
    edges: @hashmap.HashMap::new(),
    link_count: 0,
    cut_count: 0,
  }
  for i = 0; i < n; i = i + 1 {
    let id = ett.next_id
    ett.next_id = id + 1
    let p = ett.next_prio()
    ett.self_nodes.push(TreapNode::new(id, p, true, init_vals[i]))
  }
  ett
}

fn EulerTourTree::connected(self : EulerTourTree, u : Int, v : Int) -> Bool {
  find_treap_root(self.self_nodes[u]).id ==
  find_treap_root(self.self_nodes[v]).id
}

fn EulerTourTree::reroot(self : EulerTourTree, u : Int) -> Unit {
  let _ = rotate_to_front(self.self_nodes[u])
}

fn EulerTourTree::has_edge(self : EulerTourTree, u : Int, v : Int) -> Bool {
  if u == v || u < 0 || v < 0 || u >= self.n || v >= self.n {
    return false
  }
  self.edges.contains(edge_pair_key(u, v))
}

fn EulerTourTree::link(self : EulerTourTree, u : Int, v : Int) -> Bool {
  if u == v || self.connected(u, v) {
    return false
  }
  let ru = rotate_to_front(self.self_nodes[u])
  let rv = rotate_to_front(self.self_nodes[v])

  let id_uv = self.next_id
  self.next_id = id_uv + 1
  let e_uv = TreapNode::new(id_uv, self.next_prio(), false, 0L)

  let id_vu = self.next_id
  self.next_id = id_vu + 1
  let e_vu = TreapNode::new(id_vu, self.next_prio(), false, 0L)

  self.edges.set(edge_pair_key(u, v), (e_uv, e_vu))

  let left = merge_treap(Some(ru), Some(e_uv))
  let right = merge_treap(Some(rv), Some(e_vu))
  let _ = merge_treap(left, right)
  self.link_count = self.link_count + 1
  true
}

fn EulerTourTree::cut(self : EulerTourTree, u : Int, v : Int) -> Bool {
  let k = edge_pair_key(u, v)
  match self.edges.get(k) {
    None => false
    Some((e_uv, e_vu)) => {
      self.edges.remove(k)
      let (root1, idx1) = expose_and_index(e_uv)
      let (_, idx2) = expose_and_index(e_vu)

      let p1 = if idx1 < idx2 { idx1 } else { idx2 }
      let p2 = if idx1 < idx2 { idx2 } else { idx1 }

      let (t_left, r1) = split_treap(Some(root1), p1)
      let (_, r2) = split_treap(r1, 1)
      let (t_mid, r3) = split_treap(r2, p2 - p1 - 1)
      let (_, t_right) = split_treap(r3, 1)

      let _ = t_mid
      let _ = merge_treap(t_left, t_right)
      self.cut_count = self.cut_count + 1
      true
    }
  }
}

fn EulerTourTree::add_vertex(
  self : EulerTourTree,
  u : Int,
  delta : Int64,
) -> Unit {
  add_single_node(self.self_nodes[u], delta)
}

fn EulerTourTree::add_component(
  self : EulerTourTree,
  u : Int,
  delta : Int64,
) -> Unit {
  let root = find_treap_root(self.self_nodes[u])
  apply_add(root, delta)
}

fn EulerTourTree::query_component(self : EulerTourTree, u : Int) -> CompStats {
  let root = find_treap_root(self.self_nodes[u])
  {
    vcount: root.vcount,
    sum: root.sum,
    min_val: root.min_val,
    max_val: root.max_val,
  }
}

/// Temporarily cuts edge (u, parent_node) to isolate u's subtree in O(log N),
/// queries its aggregate, and restores the edge.
fn EulerTourTree::query_subtree(
  self : EulerTourTree,
  u : Int,
  parent_node : Int,
) -> CompStats {
  if !self.cut(u, parent_node) {
    abort("query_subtree called on non-existent edge")
  }
  let res = self.query_component(u)
  if !self.link(u, parent_node) {
    abort("query_subtree failed to re-link edge")
  }
  res
}

/// Temporarily cuts edge (u, parent_node), applies O(1) lazy subtree addition
/// to u's subtree, and restores the edge.
fn EulerTourTree::add_subtree(
  self : EulerTourTree,
  u : Int,
  parent_node : Int,
  delta : Int64,
) -> Unit {
  if !self.cut(u, parent_node) {
    abort("add_subtree called on non-existent edge")
  }
  self.add_component(u, delta)
  if !self.link(u, parent_node) {
    abort("add_subtree failed to re-link edge")
  }
}
