// ============================================================================
// Nice Tree Decomposition Normalization, Invariant Verification & MWIS DP
// ============================================================================

priv enum NiceKind {
  Leaf
  Introduce(Int)
  Forget(Int)
  Join
}

priv struct NiceNode {
  id : Int
  kind : NiceKind
  bag : Array[Int]
  children : Array[Int]
}

priv struct NiceTree {
  nodes : Array[NiceNode]
  root : Int
  leaf_count : Int
  intro_count : Int
  forget_count : Int
  join_count : Int
}

fn clone_arr(a : Array[Int]) -> Array[Int] {
  let out : Array[Int] = []
  for i = 0; i < a.length(); i = i + 1 {
    out.push(a[i])
  }
  out
}

fn contains_sorted(a : Array[Int], x : Int) -> Bool {
  let mut lo = 0
  let mut hi = a.length() - 1
  while lo <= hi {
    let mid = (lo + hi) / 2
    let v = a[mid]
    if v == x {
      return true
    } else if v < x {
      lo = mid + 1
    } else {
      hi = mid - 1
    }
  }
  false
}

fn add_sorted(a : Array[Int], x : Int) -> Array[Int] {
  let out : Array[Int] = []
  let mut inserted = false
  for i = 0; i < a.length(); i = i + 1 {
    if !inserted && x < a[i] {
      out.push(x)
      inserted = true
    }
    out.push(a[i])
  }
  if !inserted {
    out.push(x)
  }
  out
}

fn remove_sorted(a : Array[Int], x : Int) -> Array[Int] {
  let out : Array[Int] = []
  for i = 0; i < a.length(); i = i + 1 {
    if a[i] != x {
      out.push(a[i])
    }
  }
  out
}

fn bags_equal(a : Array[Int], b : Array[Int]) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for i = 0; i < a.length(); i = i + 1 {
    if a[i] != b[i] {
      return false
    }
  }
  true
}

fn build_nice_tree(et : ElimTree) -> NiceTree {
  let nodes : Array[NiceNode] = []

  fn add_node(kind : NiceKind, bag : Array[Int], ch : Array[Int]) -> Int {
    let id = nodes.length()
    nodes.push({ id, kind, bag, children: ch })
    id
  }

  // Transform a child node `cid` with bag `cur_bag` to match `target_bag`
  fn morph_bag(cid : Int, target_bag : Array[Int]) -> Int {
    let mut cur_id = cid
    let mut cur_bag = clone_arr(nodes[cid].bag)
    // First forget elements in cur_bag \ target_bag
    let to_forget : Array[Int] = []
    for i = 0; i < cur_bag.length(); i = i + 1 {
      let x = cur_bag[i]
      if !contains_sorted(target_bag, x) {
        to_forget.push(x)
      }
    }
    for i = 0; i < to_forget.length(); i = i + 1 {
      let x = to_forget[i]
      cur_bag = remove_sorted(cur_bag, x)
      cur_id = add_node(Forget(x), clone_arr(cur_bag), [cur_id])
    }
    // Then introduce elements in target_bag \ cur_bag
    for i = 0; i < target_bag.length(); i = i + 1 {
      let x = target_bag[i]
      if !contains_sorted(cur_bag, x) {
        cur_bag = add_sorted(cur_bag, x)
        cur_id = add_node(Introduce(x), clone_arr(cur_bag), [cur_id])
      }
    }
    cur_id
  }

  fn convert(u : Int) -> Int {
    let target_bag = et.bags[u]
    let ch = et.children[u]
    if ch.length() == 0 {
      let leaf = add_node(Leaf, [], [])
      return morph_bag(leaf, target_bag)
    }
    if ch.length() == 1 {
      let c_nice = convert(ch[0])
      return morph_bag(c_nice, target_bag)
    }
    // Multi-child: convert each child, morph to target_bag, and combine with Join nodes
    let morphed : Array[Int] = []
    for i = 0; i < ch.length(); i = i + 1 {
      let c_nice = convert(ch[i])
      morphed.push(morph_bag(c_nice, target_bag))
    }
    let mut acc = morphed[0]
    for i = 1; i < morphed.length(); i = i + 1 {
      acc = add_node(Join, clone_arr(target_bag), [acc, morphed[i]])
    }
    acc
  }

  let top = convert(et.root)
  // Ensure root has empty bag for clean DP extraction
  let root = morph_bag(top, [])

  let mut leaf_count = 0
  let mut intro_count = 0
  let mut forget_count = 0
  let mut join_count = 0
  for i = 0; i < nodes.length(); i = i + 1 {
    match nodes[i].kind {
      Leaf => leaf_count = leaf_count + 1
      Introduce(_) => intro_count = intro_count + 1
      Forget(_) => forget_count = forget_count + 1
      Join => join_count = join_count + 1
    }
  }
  {
    nodes,
    root,
    leaf_count,
    intro_count,
    forget_count,
    join_count,
  }
}

fn verify_nice_tree(g : Graph, nt : NiceTree) -> Unit {
  let n_nodes = nt.nodes.length()
  let parent_of = Array::make(n_nodes, -1)
  let adj : Array[Array[Int]] = Array::makei(n_nodes, fn(_) { [] })

  for i = 0; i < n_nodes; i = i + 1 {
    let nd = nt.nodes[i]
    match nd.kind {
      Leaf => {
        if nd.bag.length() != 0 || nd.children.length() != 0 {
          abort("invalid Leaf node")
        }
      }
      Introduce(v) => {
        if nd.children.length() != 1 {
          abort("Introduce must have 1 child")
        }
        let c = nt.nodes[nd.children[0]]
        if contains_sorted(c.bag, v) || !bags_equal(nd.bag, add_sorted(c.bag, v)) {
          abort("invalid Introduce bag transition")
        }
      }
      Forget(v) => {
        if nd.children.length() != 1 {
          abort("Forget must have 1 child")
        }
        let c = nt.nodes[nd.children[0]]
        if !contains_sorted(c.bag, v) || !bags_equal(nd.bag, remove_sorted(c.bag, v)) {
          abort("invalid Forget bag transition")
        }
      }
      Join => {
        if nd.children.length() != 2 {
          abort("Join must have 2 children")
        }
        let c0 = nt.nodes[nd.children[0]]
        let c1 = nt.nodes[nd.children[1]]
        if !bags_equal(nd.bag, c0.bag) || !bags_equal(nd.bag, c1.bag) {
          abort("invalid Join bag equality")
        }
      }
    }
    for j = 0; j < nd.children.length(); j = j + 1 {
      let c = nd.children[j]
      parent_of[c] = i
      adj[i].push(c)
      adj[c].push(i)
    }
  }

  // Verify every edge (u, v) appears together in at least one bag
  for u = 0; u < g.n; u = u + 1 {
    for j = 0; j < g.adj[u].length(); j = j + 1 {
      let v = g.adj[u][j]
      if u < v {
        let mut found = false
        for k = 0; k < n_nodes; k = k + 1 {
          let bag = nt.nodes[k].bag
          if contains_sorted(bag, u) && contains_sorted(bag, v) {
            found = true
            break
          }
        }
        if !found {
          abort("edge missing from all bags")
        }
      }
    }
  }

  // Verify running intersection property via Deque BFS and HashMap vertex->nodes index
  let v_nodes : @hashmap.HashMap[Int, Array[Int]] = @hashmap.new()
  for v = 0; v < g.n; v = v + 1 {
    v_nodes.set(v, [])
  }
  for k = 0; k < n_nodes; k = k + 1 {
    let bag = nt.nodes[k].bag
    for i = 0; i < bag.length(); i = i + 1 {
      match v_nodes.get(bag[i]) {
        Some(arr) => arr.push(k)
        None => ()
      }
    }
  }

  let visited = Array::make(n_nodes, -1)
  for v = 0; v < g.n; v = v + 1 {
    let occ = match v_nodes.get(v) {
      Some(arr) => arr
      None => []
    }
    if occ.length() == 0 {
      abort("vertex missing from nice tree")
    }
    let q : @deque.Deque[Int] = @deque.new()
    q.push_back(occ[0])
    visited[occ[0]] = v
    let mut reached = 0
    while !q.is_empty() {
      let cur = q.pop_front().unwrap()
      reached = reached + 1
      let nbrs = adj[cur]
      for j = 0; j < nbrs.length(); j = j + 1 {
        let nx = nbrs[j]
        if visited[nx] != v && contains_sorted(nt.nodes[nx].bag, v) {
          visited[nx] = v
          q.push_back(nx)
        }
      }
    }
    if reached != occ.length() {
      abort("running intersection violated")
    }
  }
}

fn solve_mwis_nice_tree(g : Graph, nt : NiceTree) -> Int {
  let n_nodes = nt.nodes.length()
  let tables : Array[Array[Int]] = Array::makei(n_nodes, fn(_) { [] })

  fn bit_index(bag : Array[Int], v : Int) -> Int {
    for i = 0; i < bag.length(); i = i + 1 {
      if bag[i] == v {
        return i
      }
    }
    -1
  }

  fn insert_bit(mask : Int, pos : Int, bit : Int) -> Int {
    let low_mask = (1 << pos) - 1
    let low = mask & low_mask
    let high = (mask ^ low) << 1
    high | (bit << pos) | low
  }

  fn run_dp(u : Int) -> Unit {
    let nd = nt.nodes[u]
    for i = 0; i < nd.children.length(); i = i + 1 {
      run_dp(nd.children[i])
    }
    let sz = nd.bag.length()
    let total_masks = 1 << sz
    let dp = Array::make(total_masks, -1)

    match nd.kind {
      Leaf => {
        dp[0] = 0
      }
      Introduce(v) => {
        let cid = nd.children[0]
        let c_bag = nt.nodes[cid].bag
        let c_dp = tables[cid]
        let pos = bit_index(nd.bag, v)
        let wv = g.weights[v]
        for cm = 0; cm < c_dp.length(); cm = cm + 1 {
          let val = c_dp[cm]
          if val < 0 {
            continue
          }
          let m0 = insert_bit(cm, pos, 0)
          if val > dp[m0] {
            dp[m0] = val
          }
          // Check if v has any edge to vertices currently in cm
          let mut conflict = false
          for bi = 0; bi < c_bag.length(); bi = bi + 1 {
            if (cm & (1 << bi)) != 0 && g.adj_mat[v][c_bag[bi]] {
              conflict = true
              break
            }
          }
          if !conflict {
            let m1 = insert_bit(cm, pos, 1)
            let cand = val + wv
            if cand > dp[m1] {
              dp[m1] = cand
            }
          }
        }
      }
      Forget(v) => {
        let cid = nd.children[0]
        let c_bag = nt.nodes[cid].bag
        let c_dp = tables[cid]
        let pos = bit_index(c_bag, v)
        for m = 0; m < total_masks; m = m + 1 {
          let cm0 = insert_bit(m, pos, 0)
          let cm1 = insert_bit(m, pos, 1)
          let a = c_dp[cm0]
          let b = c_dp[cm1]
          dp[m] = if a > b { a } else { b }
        }
      }
      Join => {
        let l_dp = tables[nd.children[0]]
        let r_dp = tables[nd.children[1]]
        for m = 0; m < total_masks; m = m + 1 {
          let lv = l_dp[m]
          let rv = r_dp[m]
          if lv >= 0 && rv >= 0 {
            let mut dup_w = 0
            for bi = 0; bi < sz; bi = bi + 1 {
              if (m & (1 << bi)) != 0 {
                dup_w = dup_w + g.weights[nd.bag[bi]]
              }
            }
            dp[m] = lv + rv - dup_w
          }
        }
      }
    }
    tables[u] = dp
  }

  run_dp(nt.root)
  tables[nt.root][0]
}

fn solve_mwis_exact_bnb(g : Graph) -> Int {
  let n = g.n
  let suffix_sum = Array::make(n + 1, 0)
  for i = n - 1; i >= 0; i = i - 1 {
    suffix_sum[i] = suffix_sum[i + 1] + g.weights[i]
  }
  let chosen = Array::make(n, false)
  let mut best = 0

  fn dfs(idx : Int, cur_w : Int) -> Unit {
    if cur_w + suffix_sum[idx] <= best {
      return
    }
    if idx == n {
      if cur_w > best {
        best = cur_w
      }
      return
    }
    let mut ok = true
    for j = 0; j < g.adj[idx].length(); j = j + 1 {
      let nb = g.adj[idx][j]
      if nb < idx && chosen[nb] {
        ok = false
        break
      }
    }
    if ok {
      chosen[idx] = true
      dfs(idx + 1, cur_w + g.weights[idx])
      chosen[idx] = false
    }
    dfs(idx + 1, cur_w)
  }

  dfs(0, 0)
  best
}
