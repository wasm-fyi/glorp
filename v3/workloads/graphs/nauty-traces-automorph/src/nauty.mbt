pub struct CanonResult {
  canon_lab : Array[Int]
  canon_hash : UInt64
  group_order : @bigint.BigInt
  num_gens : Int
  num_orbits : Int
  tree_nodes : Int
  pruned_nodes : Int
}

struct SearchCtx {
  g : Graph
  mut has_first : Bool
  mut first_lab : Array[Int]
  mut first_inv : Array[Int]
  mut has_best : Bool
  mut best_lab : Array[Int]
  mut best_trace : Array[Int]
  mut best_mat : Array[Int]
  aut_gens : Array[Array[Int]]
  mut tree_nodes : Int
  mut pruned_nodes : Int
  ind_path : Array[Int]
}

fn compare_int_arrays(a : Array[Int], b : Array[Int]) -> Int {
  let la = a.length()
  let lb = b.length()
  let m = if la < lb { la } else { lb }
  for i = 0; i < m; i = i + 1 {
    if a[i] < b[i] {
      return -1
    } else if a[i] > b[i] {
      return 1
    }
  }
  if la < lb {
    -1
  } else if la > lb {
    1
  } else {
    0
  }
}

fn build_adj_vec(g : Graph, lab : Array[Int]) -> Array[Int] {
  let n = g.n
  let vec : Array[Int] = []
  for i = 0; i < n; i = i + 1 {
    let u = lab[i]
    for j = i + 1; j < n; j = j + 1 {
      let v = lab[j]
      vec.push(if g.has_edge(u, v) { 1 } else { 0 })
    }
  }
  vec
}

fn is_automorphism(g : Graph, lab_a : Array[Int], lab_b : Array[Int]) -> Bool {
  let n = g.n
  for i = 0; i < n; i = i + 1 {
    let ua = lab_a[i]
    let ub = lab_b[i]
    for j = i + 1; j < n; j = j + 1 {
      if g.has_edge(ua, lab_a[j]) != g.has_edge(ub, lab_b[j]) {
        return false
      }
    }
  }
  true
}

// Check if vertex v is in the same orbit as any vertex in explored under generators fixing ind_path[0..depth]
fn in_stabilizer_orbit(
  n : Int,
  aut_gens : Array[Array[Int]],
  fixed_verts : Array[Int],
  explored : Array[Int],
  cand : Int,
) -> Bool {
  if explored.length() == 0 || aut_gens.length() == 0 {
    return false
  }
  // Collect generators that fix every vertex in fixed_verts
  let stab_gens : Array[Array[Int]] = []
  for gi = 0; gi < aut_gens.length(); gi = gi + 1 {
    let gen = aut_gens[gi]
    let mut fixes_all = true
    for fi = 0; fi < fixed_verts.length(); fi = fi + 1 {
      let fv = fixed_verts[fi]
      if gen[fv] != fv {
        fixes_all = false
        break
      }
    }
    if fixes_all {
      stab_gens.push(gen)
    }
  }
  if stab_gens.length() == 0 {
    return false
  }
  // BFS from explored vertices using stab_gens and their inverses
  let visited = Array::make(n, false)
  let q : @deque.Deque[Int] = @deque.new()
  for i = 0; i < explored.length(); i = i + 1 {
    let u = explored[i]
    if !visited[u] {
      visited[u] = true
      q.push_back(u)
    }
  }
  while !q.is_empty() {
    let u = match q.pop_front() {
      Some(x) => x
      None => break
    }
    if u == cand {
      return true
    }
    for gi = 0; gi < stab_gens.length(); gi = gi + 1 {
      let gen = stab_gens[gi]
      let w = gen[u]
      if !visited[w] {
        visited[w] = true
        if w == cand {
          return true
        }
        q.push_back(w)
      }
    }
  }
  false
}

fn search_node(
  ctx : SearchCtx,
  part : Partition,
  acc_trace : Array[Int],
) -> Unit {
  ctx.tree_nodes += 1
  let n = ctx.g.n

  if part.num_cells == n {
    // Reorder lab according to cell_start so cell order defines canonical positions
    let canon_order = Array::make(n, 0)
    for cid = 0; cid < n; cid = cid + 1 {
      canon_order[part.cell_start[cid]] = part.lab[part.cell_start[cid]]
    }
    let mat = build_adj_vec(ctx.g, canon_order)
    if !ctx.has_first {
      ctx.has_first = true
      ctx.first_lab = canon_order.copy()
      ctx.first_inv = Array::make(n, 0)
      for i = 0; i < n; i = i + 1 {
        ctx.first_inv[canon_order[i]] = i
      }
      ctx.has_best = true
      ctx.best_lab = canon_order
      ctx.best_trace = acc_trace.copy()
      ctx.best_mat = mat
      return
    }

    if is_automorphism(ctx.g, ctx.first_lab, canon_order) {
      // Generator g(first_lab[i]) = canon_order[i]
      let gen = Array::make(n, 0)
      let mut is_id = true
      for i = 0; i < n; i = i + 1 {
        let img = canon_order[i]
        let src = ctx.first_lab[i]
        gen[src] = img
        if img != src {
          is_id = false
        }
      }
      if !is_id {
        ctx.aut_gens.push(gen)
      }
    }

    let cmp_tr = compare_int_arrays(acc_trace, ctx.best_trace)
    if cmp_tr < 0 || (cmp_tr == 0 && compare_int_arrays(mat, ctx.best_mat) < 0) {
      ctx.best_lab = canon_order
      ctx.best_trace = acc_trace.copy()
      ctx.best_mat = mat
    }
    return
  }

  let tcid = part.select_target_cell(ctx.g)
  if tcid < 0 {
    return
  }
  let ts = part.cell_start[tcid]
  let tlen = part.cell_len[tcid]
  let candidates : Array[Int] = []
  for i = ts; i < ts + tlen; i = i + 1 {
    candidates.push(part.lab[i])
  }

  let explored : Array[Int] = []
  for ci = 0; ci < candidates.length(); ci = ci + 1 {
    let v = candidates[ci]
    if in_stabilizer_orbit(n, ctx.aut_gens, ctx.ind_path, explored, v) {
      ctx.pruned_nodes += 1
      continue
    }
    explored.push(v)

    let child = part.clone()
    child.individualize(v)
    let step_trace = child.refine(ctx.g)

    let next_trace = acc_trace.copy()
    for si = 0; si < step_trace.length(); si = si + 1 {
      next_trace.push(step_trace[si])
    }

    // Trace prefix pruning against best_trace
    if ctx.has_best {
      let cmp_len = if next_trace.length() < ctx.best_trace.length() {
        next_trace.length()
      } else {
        ctx.best_trace.length()
      }
      let mut prefix_cmp = 0
      for k = 0; k < cmp_len; k = k + 1 {
        if next_trace[k] < ctx.best_trace[k] {
          prefix_cmp = -1
          break
        } else if next_trace[k] > ctx.best_trace[k] {
          prefix_cmp = 1
          break
        }
      }
      if prefix_cmp > 0 {
        ctx.pruned_nodes += 1
        continue
      }
    }

    ctx.ind_path.push(v)
    search_node(ctx, child, next_trace)
    let _ = ctx.ind_path.pop()
  }
}

// Compute exact automorphism group order via Schreier-Sims-like orbit-stabilizer chain on base vertices
fn compute_group_order_and_orbits(
  n : Int,
  gens : Array[Array[Int]],
) -> (@bigint.BigInt, Int) {
  // First count global vertex orbits
  let vis = Array::make(n, false)
  let mut num_orbits = 0
  let q : @deque.Deque[Int] = @deque.new()
  for start = 0; start < n; start = start + 1 {
    if !vis[start] {
      num_orbits += 1
      vis[start] = true
      q.push_back(start)
      while !q.is_empty() {
        let u = match q.pop_front() {
          Some(x) => x
          None => break
        }
        for gi = 0; gi < gens.length(); gi = gi + 1 {
          let w = gens[gi][u]
          if !vis[w] {
            vis[w] = true
            q.push_back(w)
          }
        }
      }
    }
  }

  // Orbit-stabilizer product along sequential base 0..n-1 with closure
  let mut order = @bigint.BigInt::from_int(1)
  let mut cur_gens = gens
  for b = 0; b < n; b = b + 1 {
    if cur_gens.length() == 0 {
      break
    }
    // BFS orbit of b under cur_gens, recording Schreier coset reps
    let rep_found = Array::make(n, false)
    let rep_perm : Array[Array[Int]] = Array::make(n, [])
    let id_perm = Array::makei(n, fn(i) { i })
    rep_found[b] = true
    rep_perm[b] = id_perm
    let orbit : Array[Int] = [b]
    let oq : @deque.Deque[Int] = @deque.new()
    oq.push_back(b)
    while !oq.is_empty() {
      let u = match oq.pop_front() {
        Some(x) => x
        None => break
      }
      for gi = 0; gi < cur_gens.length(); gi = gi + 1 {
        let gen = cur_gens[gi]
        let w = gen[u]
        if !rep_found[w] {
          rep_found[w] = true
          // rep_perm[w] = gen o rep_perm[u]
          let comp = Array::make(n, 0)
          for k = 0; k < n; k = k + 1 {
            comp[k] = gen[rep_perm[u][k]]
          }
          rep_perm[w] = comp
          orbit.push(w)
          oq.push_back(w)
        }
      }
    }
    let orb_sz = orbit.length()
    if orb_sz > 1 {
      order = order * @bigint.BigInt::from_int(orb_sz)
    }
    // Build Schreier generators stabilizing b: rep(g(u))^{-1} o g o rep(u)
    let next_gens : Array[Array[Int]] = []
    let seen_sig : @hashmap.HashMap[UInt64, Bool] = @hashmap.new()
    for oi = 0; oi < orb_sz; oi = oi + 1 {
      let u = orbit[oi]
      let ru = rep_perm[u]
      for gi = 0; gi < cur_gens.length(); gi = gi + 1 {
        let gen = cur_gens[gi]
        let w = gen[u]
        let rw = rep_perm[w]
        // Compute rw^{-1}
        let rw_inv = Array::make(n, 0)
        for k = 0; k < n; k = k + 1 {
          rw_inv[rw[k]] = k
        }
        let sgen = Array::make(n, 0)
        let mut is_id = true
        let mut sig = 14695981039346656037UL
        for k = 0; k < n; k = k + 1 {
          let val = rw_inv[gen[ru[k]]]
          sgen[k] = val
          if val != k {
            is_id = false
          }
          sig = fnv_step(sig, val.to_uint64())
        }
        if !is_id && !seen_sig.contains(sig) {
          seen_sig.set(sig, true)
          if next_gens.length() < 24 {
            next_gens.push(sgen)
          }
        }
      }
    }
    cur_gens = next_gens
  }
  (order, num_orbits)
}

pub fn solve_canonical(g : Graph) -> CanonResult {
  let n = g.n
  let part = Partition::new_unit(n)
  // Initial split by degree
  let deg_trace : Array[Int] = []
  part.split_by_key(0, g.deg, deg_trace)
  let init_trace = part.refine(g)
  for i = 0; i < init_trace.length(); i = i + 1 {
    deg_trace.push(init_trace[i])
  }

  let ctx : SearchCtx = {
    g,
    has_first: false,
    first_lab: [],
    first_inv: [],
    has_best: false,
    best_lab: [],
    best_trace: [],
    best_mat: [],
    aut_gens: [],
    tree_nodes: 0,
    pruned_nodes: 0,
    ind_path: [],
  }
  search_node(ctx, part, deg_trace)

  let mut h = 14695981039346656037UL
  h = fnv_step(h, n.to_uint64())
  for i = 0; i < ctx.best_mat.length(); i = i + 1 {
    h = fnv_step(h, ctx.best_mat[i].to_uint64())
  }
  let (group_order, num_orbits) = compute_group_order_and_orbits(n, ctx.aut_gens)
  {
    canon_lab: ctx.best_lab,
    canon_hash: mix64(h),
    group_order,
    num_gens: ctx.aut_gens.length(),
    num_orbits,
    tree_nodes: ctx.tree_nodes,
    pruned_nodes: ctx.pruned_nodes,
  }
}
