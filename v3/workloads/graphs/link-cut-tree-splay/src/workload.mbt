// Deterministic PRNG + Link-Cut Tree workloads:
//   1. Verified differential fuzzing against ForestOracle (BFS)
//   2. Dynamic Minimum Spanning Tree edge-replacement maintenance + Kruskal check
//   3. Large-scale dynamic forest reroot, LCA, and path-aggregate stress

struct Rng {
  mut state : UInt64
}

fn Rng::new(seed : UInt64) -> Rng {
  { state: seed }
}

fn Rng::next_u64(self : Rng) -> UInt64 {
  let z0 = self.state + 0x9e3779b97f4a7c15UL
  self.state = z0
  let z1 = (z0 ^ (z0 >> 30)) * 0xbf58476d1ce4e5b9UL
  let z2 = (z1 ^ (z1 >> 27)) * 0x94d049bb133111ebUL
  z2 ^ (z2 >> 31)
}

fn Rng::next_int(self : Rng, bound : Int) -> Int {
  (self.next_u64() % bound.to_uint64()).to_int()
}

fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn run_verified_dynamic_forest(seed : UInt64) -> UInt64 {
  let rng = Rng::new(seed)
  let n = 120
  let vals : Array[Int64] = Array::new(capacity=n)
  for i = 0; i < n; i = i + 1 {
    vals.push((rng.next_int(2000) - 500).to_int64())
  }
  let lct = LinkCutTree::new(n, vals)
  let oracle = ForestOracle::new(n, vals)
  let edge_u : Array[Int] = Array::new(capacity=256)
  let edge_v : Array[Int] = Array::new(capacity=256)

  let mut h : UInt64 = 0x1122334455667788UL
  for step = 0; step < 1200; step = step + 1 {
    let op = rng.next_int(10)
    if op < 4 {
      // Try linking two random vertices
      let u = rng.next_int(n)
      let v = rng.next_int(n)
      let ok_lct = lct.link(u, v)
      let ok_orc = oracle.link(u, v)
      if ok_lct != ok_orc {
        abort("LCT link mismatch against BFS oracle")
      }
      if ok_lct {
        edge_u.push(u)
        edge_v.push(v)
      }
      h = mix64(h, if ok_lct { 1UL } else { 0UL })
    } else if op < 6 && edge_u.length() > 0 {
      // Cut an existing edge
      let idx = rng.next_int(edge_u.length())
      let last = edge_u.length() - 1
      let u = edge_u[idx]
      let v = edge_v[idx]
      edge_u[idx] = edge_u[last]
      edge_v[idx] = edge_v[last]
      ignore(edge_u.pop())
      ignore(edge_v.pop())
      let ok_lct = lct.cut(u, v)
      let ok_orc = oracle.cut(u, v)
      if !ok_lct || ok_lct != ok_orc {
        abort("LCT cut mismatch against BFS oracle")
      }
    } else if op == 6 {
      // Update node value
      let u = rng.next_int(n)
      let w = (rng.next_int(4000) - 1000).to_int64()
      lct.set_val(u, w)
      oracle.set_val(u, w)
    } else {
      // Query connectivity and path aggregates
      let u = rng.next_int(n)
      let v = rng.next_int(n)
      let c1 = lct.connected(u, v)
      let c2 = oracle.connected(u, v)
      if c1 != c2 {
        abort("LCT connected mismatch against BFS oracle")
      }
      if c1 {
        let s1 = lct.query_path(u, v)
        let s2 = oracle.query_path(u, v)
        if s1.sum != s2.sum ||
          s1.max_v != s2.max_v ||
          s1.xor_v != s2.xor_v ||
          s1.len != s2.len {
          abort("LCT path stats mismatch against BFS oracle")
        }
        h = mix64(h, s1.sum.reinterpret_as_uint64())
        h = mix64(h, s1.max_v.reinterpret_as_uint64())
        h = mix64(h, s1.xor_v.reinterpret_as_uint64())
      }
    }
  }
  h
}

priv struct RawEdge {
  u : Int
  v : Int
  w : Int64
}

fn dsu_find(parent : Array[Int], x_in : Int) -> Int {
  let mut x = x_in
  while parent[x] != x {
    parent[x] = parent[parent[x]]
    x = parent[x]
  }
  x
}

fn run_dynamic_mst_maintenance(seed : UInt64) -> UInt64 {
  let rng = Rng::new(seed)
  let n_verts = 240
  let max_edges = 1400
  let total_nodes = n_verts + max_edges

  let init_vals : Array[Int64] = Array::make(total_nodes, -1L)
  let lct = LinkCutTree::new(total_nodes, init_vals)

  let all_edges : Array[RawEdge] = Array::new(capacity=max_edges)
  let edge_active : Array[Bool] = Array::make(max_edges, false)
  let mut cur_mst_weight = 0L
  let mut tree_edge_cnt = 0

  for ei = 0; ei < max_edges; ei = ei + 1 {
    let u = rng.next_int(n_verts)
    let mut v = rng.next_int(n_verts)
    if v == u {
      v = (u + 1) % n_verts
    }
    let w = (1 + rng.next_int(10000)).to_int64()
    all_edges.push({ u, v, w })

    let e_node = n_verts + ei
    lct.set_val(e_node, w)

    if !lct.connected(u, v) {
      ignore(lct.link(u, e_node))
      ignore(lct.link(e_node, v))
      edge_active[ei] = true
      cur_mst_weight = cur_mst_weight + w
      tree_edge_cnt = tree_edge_cnt + 1
    } else {
      let stats = lct.query_path(u, v)
      if w < stats.max_v {
        let old_node = stats.max_id
        let old_idx = old_node - n_verts
        let old_e = all_edges[old_idx]
        if !lct.cut(old_e.u, old_node) || !lct.cut(old_node, old_e.v) {
          abort("Dynamic MST cut failed")
        }
        edge_active[old_idx] = false
        cur_mst_weight = cur_mst_weight - old_e.w

        ignore(lct.link(u, e_node))
        ignore(lct.link(e_node, v))
        edge_active[ei] = true
        cur_mst_weight = cur_mst_weight + w
      }
    }
  }

  // Verify against static Kruskal MST over all 1400 edges
  let sorted = all_edges.copy()
  sorted.sort_by(fn(a, b) {
    if a.w < b.w {
      -1
    } else if a.w > b.w {
      1
    } else {
      0
    }
  })
  let parent : Array[Int] = Array::new(capacity=n_verts)
  for i = 0; i < n_verts; i = i + 1 {
    parent.push(i)
  }
  let mut static_weight = 0L
  let mut static_cnt = 0
  for i = 0; i < sorted.length(); i = i + 1 {
    let e = sorted[i]
    let ru = dsu_find(parent, e.u)
    let rv = dsu_find(parent, e.v)
    if ru != rv {
      parent[rv] = ru
      static_weight = static_weight + e.w
      static_cnt = static_cnt + 1
    }
  }

  if cur_mst_weight != static_weight || tree_edge_cnt != static_cnt {
    abort("Dynamic MST total weight mismatch against static Kruskal")
  }

  let mut h = cur_mst_weight.reinterpret_as_uint64()
  h = mix64(h, tree_edge_cnt.to_uint64())
  for i = 0; i < max_edges; i = i + 1 {
    if edge_active[i] {
      h = mix64(h, i.to_uint64())
    }
  }
  h
}

fn run_large_forest_stress(seed : UInt64) -> UInt64 {
  let rng = Rng::new(seed)
  let n = 1600
  let vals : Array[Int64] = Array::new(capacity=n)
  for i = 0; i < n; i = i + 1 {
    vals.push((rng.next_int(50000) - 10000).to_int64())
  }
  let lct = LinkCutTree::new(n, vals)

  // Build an initial spanning forest of 4 chains + binary trees
  let edges_u : Array[Int] = Array::new(capacity=n)
  let edges_v : Array[Int] = Array::new(capacity=n)
  for i = 1; i < n; i = i + 1 {
    if (i % 400) != 0 {
      let p = if (i % 400) < 200 { i - 1 } else { i - ((i % 400) + 1) / 2 }
      if lct.link(i, p) {
        edges_u.push(i)
        edges_v.push(p)
      }
    }
  }

  let mut h : UInt64 = 0xdeadbeefcafebabeUL
  for step = 0; step < 3600; step = step + 1 {
    let op = step % 5
    if op == 0 && edges_u.length() > 0 {
      // Cut a random edge and relink across components
      let idx = rng.next_int(edges_u.length())
      let last = edges_u.length() - 1
      let u = edges_u[idx]
      let v = edges_v[idx]
      edges_u[idx] = edges_u[last]
      edges_v[idx] = edges_v[last]
      ignore(edges_u.pop())
      ignore(edges_v.pop())
      if lct.cut(u, v) {
        let a = rng.next_int(n)
        let b = rng.next_int(n)
        if lct.link(a, b) {
          edges_u.push(a)
          edges_v.push(b)
        } else {
          // Restore cut edge if (a, b) was already connected
          ignore(lct.link(u, v))
          edges_u.push(u)
          edges_v.push(v)
        }
      }
    } else if op == 1 {
      let u = rng.next_int(n)
      lct.make_root(u)
      lct.set_val(u, (rng.next_int(100000) - 25000).to_int64())
    } else if op == 2 {
      let u = rng.next_int(n)
      let v = rng.next_int(n)
      if lct.connected(u, v) {
        let st = lct.query_path(u, v)
        h = mix64(h, st.sum.reinterpret_as_uint64())
        h = mix64(h, st.max_v.reinterpret_as_uint64())
        h = mix64(h, st.len.to_uint64())
      }
    } else if op == 3 {
      let u = rng.next_int(n)
      let v = rng.next_int(n)
      let r = lct.find_root(u)
      if lct.find_root(v) == r {
        let anc = lct.lca(u, v, r)
        h = mix64(h, anc.to_uint64())
      }
    } else {
      let u = rng.next_int(n)
      h = mix64(h, lct.find_root(u).to_uint64())
    }
  }
  h
}
