// Recursive Nested Dissection Tree (WasmGC ADT) + Minimum-Degree (MMD) Leaf Ordering

pub enum SepTree {
  Leaf(Array[Int])
  Branch(SepTree, SepTree, Array[Int]) // left subtree, right subtree, separator global vertex IDs
}

/// Minimum-Degree (MMD) elimination ordering on a small leaf subgraph (n <= 28)
/// Simulates exact clique elimination so local fill-in is minimized
fn min_degree_leaf_order(g : CsrGraph, global_ids : Array[Int]) -> Array[Int] {
  let n = g.n
  if n <= 2 {
    let out = Array::make(n, 0)
    for i = 0; i < n; i = i + 1 {
      out[i] = global_ids[i]
    }
    return out
  }

  // Dense adjacency bitmatrix for fast exact elimination graph updates (n <= 28)
  let adj : Array[Array[Bool]] = Array::makei(n, fn(_i) {
    Array::make(n, false)
  })
  let deg = Array::make(n, 0)
  for u = 0; u < n; u = u + 1 {
    for e = g.xadj[u]; e < g.xadj[u + 1]; e = e + 1 {
      let v = g.adjncy[e]
      if v != u && !adj[u][v] {
        adj[u][v] = true
        deg[u] = deg[u] + 1
      }
    }
  }

  let elim = Array::make(n, false)
  let order = Array::make(n, 0)
  let nbrs : Array[Int] = []

  for step = 0; step < n; step = step + 1 {
    let mut best_u = -1
    let mut best_d = 1_000_000
    for u = 0; u < n; u = u + 1 {
      if !elim[u] && deg[u] < best_d {
        best_d = deg[u]
        best_u = u
      }
    }
    elim[best_u] = true
    order[step] = global_ids[best_u]

    // Collect uneliminated neighbors of best_u and form elimination clique
    nbrs.clear()
    for v = 0; v < n; v = v + 1 {
      if !elim[v] && adj[best_u][v] {
        nbrs.push(v)
        adj[best_u][v] = false
        adj[v][best_u] = false
        deg[v] = deg[v] - 1
      }
    }
    let m = nbrs.length()
    for i = 0; i < m; i = i + 1 {
      let a = nbrs[i]
      for j = i + 1; j < m; j = j + 1 {
        let b = nbrs[j]
        if !adj[a][b] {
          adj[a][b] = true
          adj[b][a] = true
          deg[a] = deg[a] + 1
          deg[b] = deg[b] + 1
        }
      }
    }
  }
  order
}

/// Verify strict vertex-separator invariant: no edge directly connects Part0 and Part1
fn verify_separator_valid(g : CsrGraph, part : Array[Int]) -> Bool {
  for u = 0; u < g.n; u = u + 1 {
    let pu = part[u]
    if pu == 2 {
      continue
    }
    for e = g.xadj[u]; e < g.xadj[u + 1]; e = e + 1 {
      let pv = part[g.adjncy[e]]
      if pv == 1 - pu {
        return false
      }
    }
  }
  true
}

/// Recursively build WasmGC Nested Dissection tree
pub fn build_nested_dissection_tree(
  g : CsrGraph,
  global_ids : Array[Int],
  leaf_limit : Int,
  rng : Ref[UInt64],
  scorer : (Int, Int, Int, Int) -> Int,
) -> SepTree {
  if g.n <= leaf_limit {
    return Leaf(min_degree_leaf_order(g, global_ids))
  }

  let part = multilevel_vertex_separator(g, 20, rng, scorer)
  if !verify_separator_valid(g, part) {
    panic()
  }

  let p0_local : Array[Int] = []
  let p0_global : Array[Int] = []
  let p1_local : Array[Int] = []
  let p1_global : Array[Int] = []
  let sep_global : Array[Int] = []

  for u = 0; u < g.n; u = u + 1 {
    if part[u] == 0 {
      p0_local.push(u)
      p0_global.push(global_ids[u])
    } else if part[u] == 1 {
      p1_local.push(u)
      p1_global.push(global_ids[u])
    } else {
      sep_global.push(global_ids[u])
    }
  }

  // Degenerate split fallback (e.g., clique or disconnected tiny island) -> MMD leaf
  if p0_local.is_empty() || p1_local.is_empty() {
    return Leaf(min_degree_leaf_order(g, global_ids))
  }

  let g0 = extract_subgraph(g, p0_local)
  let g1 = extract_subgraph(g, p1_local)

  let left_tree = build_nested_dissection_tree(
    g0, p0_global, leaf_limit, rng, scorer,
  )
  let right_tree = build_nested_dissection_tree(
    g1, p1_global, leaf_limit, rng, scorer,
  )
  Branch(left_tree, right_tree, sep_global)
}

fn emit_postorder(
  tree : SepTree,
  perm : Array[Int],
  cursor : Ref[Int],
) -> (Int, Int) {
  match tree {
    Leaf(nodes) => {
      for i = 0; i < nodes.length(); i = i + 1 {
        perm[cursor.val] = nodes[i]
        cursor.val = cursor.val + 1
      }
      (0, 1)
    }
    Branch(left, right, sep) => {
      let (s1, d1) = emit_postorder(left, perm, cursor)
      let (s2, d2) = emit_postorder(right, perm, cursor)
      for i = 0; i < sep.length(); i = i + 1 {
        perm[cursor.val] = sep[i]
        cursor.val = cursor.val + 1
      }
      let depth = (if d1 > d2 { d1 } else { d2 }) + 1
      (s1 + s2 + sep.length(), depth)
    }
  }
}

/// Flatten SepTree into post-order elimination permutation:
/// returns multi-value (perm, iperm, total_sep_vertices, tree_depth)
pub fn flatten_sep_tree(
  tree : SepTree,
  n : Int,
) -> (Array[Int], Array[Int], Int, Int) {
  let perm = Array::make(n, -1)
  let cursor : Ref[Int] = { val: 0 }
  let (sep_total, depth) = emit_postorder(tree, perm, cursor)
  if cursor.val != n {
    panic()
  }
  let iperm = Array::make(n, -1)
  for new_id = 0; new_id < n; new_id = new_id + 1 {
    let old_id = perm[new_id]
    if old_id < 0 || old_id >= n || iperm[old_id] != -1 {
      panic()
    }
    iperm[old_id] = new_id
  }
  (perm, iperm, sep_total, depth)
}
