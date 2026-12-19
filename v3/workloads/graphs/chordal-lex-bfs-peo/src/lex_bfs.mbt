// ============================================================================
// Linear O(V + E) Partition-Refinement Lexicographic BFS (Habib et al.)
// ============================================================================

priv struct LexBfsResult {
  order : Array[Int] // lex_order[0..n-1]: visited order
  pos : Array[Int] // pos[v]: index of v in lex_order
  peo : Array[Int] // reverse of lex_order (candidate PEO)
  peo_rank : Array[Int] // peo_rank[v] = n - 1 - pos[v]
  refinements : Int
}

/// Doubly-linked partition refinement structure:
/// - Vertices sit inside a doubly-linked list ordered by partition class.
/// - Partition classes themselves form a doubly-linked list.
/// - When pivoting on `v`, each unvisited neighbor `u` moves from its current
///   partition `p` to a freshly created sub-partition placed immediately
///   BEFORE `p` in O(1) time.
fn lex_bfs(g : SimpleGraph) -> LexBfsResult {
  let n = g.n
  if n == 0 {
    return { order: [], pos: [], peo: [], peo_rank: [], refinements: 0 }
  }

  // Vertex doubly-linked list nodes: 0..n-1
  let v_prev = Array::make(n, -1)
  let v_next = Array::make(n, -1)
  let v_part = Array::make(n, 0)
  let visited = Array::make(n, false)

  for i = 0; i < n; i = i + 1 {
    v_prev[i] = i - 1
    v_next[i] = if i + 1 < n { i + 1 } else { -1 }
    v_part[i] = 0
  }

  // Partition metadata stored in growable arrays
  let p_head : Array[Int] = [0]
  let p_tail : Array[Int] = [n - 1]
  let p_prev : Array[Int] = [-1]
  let p_next : Array[Int] = [-1]
  let p_stamp : Array[Int] = [-1]
  let p_child : Array[Int] = [-1]

  let mut active_head_part = 0
  let mut refinements = 0

  fn unlink_part(p : Int) -> Unit {
    let pp = p_prev[p]
    let pn = p_next[p]
    if pp != -1 {
      p_next[pp] = pn
    } else {
      active_head_part = pn
    }
    if pn != -1 {
      p_prev[pn] = pp
    }
    p_prev[p] = -1
    p_next[p] = -1
  }

  fn insert_part_before(new_p : Int, target_p : Int) -> Unit {
    let pp = p_prev[target_p]
    p_prev[new_p] = pp
    p_next[new_p] = target_p
    p_prev[target_p] = new_p
    if pp != -1 {
      p_next[pp] = new_p
    } else {
      active_head_part = new_p
    }
  }

  fn unlink_vertex(v : Int, p : Int) -> Unit {
    let vp = v_prev[v]
    let vn = v_next[v]
    if vp != -1 {
      v_next[vp] = vn
    } else {
      p_head[p] = vn
    }
    if vn != -1 {
      v_prev[vn] = vp
    } else {
      p_tail[p] = vp
    }
    v_prev[v] = -1
    v_next[v] = -1
  }

  fn append_vertex(v : Int, p : Int) -> Unit {
    let t = p_tail[p]
    v_prev[v] = t
    v_next[v] = -1
    v_part[v] = p
    if t != -1 {
      v_next[t] = v
    } else {
      p_head[p] = v
    }
    p_tail[p] = v
  }

  let order = Array::make(n, 0)
  let pos = Array::make(n, -1)

  for step = 0; step < n; step = step + 1 {
    while active_head_part != -1 && p_head[active_head_part] == -1 {
      let empty_p = active_head_part
      unlink_part(empty_p)
    }
    if active_head_part == -1 {
      abort("Lex-BFS partition queue emptied early")
    }

    let p0 = active_head_part
    let v = p_head[p0]
    unlink_vertex(v, p0)
    if p_head[p0] == -1 {
      unlink_part(p0)
    }

    visited[v] = true
    order[step] = v
    pos[v] = step

    // Refine partitions for all unvisited neighbors of v
    let touched_parts : Array[Int] = []
    let nbrs = g.adj[v]
    for ni = 0; ni < nbrs.length(); ni = ni + 1 {
      let u = nbrs[ni]
      if visited[u] {
        continue
      }
      let p = v_part[u]
      let child_p = if p_stamp[p] == step {
        p_child[p]
      } else {
        let np = p_head.length()
        p_head.push(-1)
        p_tail.push(-1)
        p_prev.push(-1)
        p_next.push(-1)
        p_stamp.push(-1)
        p_child.push(-1)
        p_stamp[p] = step
        p_child[p] = np
        insert_part_before(np, p)
        touched_parts.push(p)
        refinements = refinements + 1
        np
      }
      unlink_vertex(u, p)
      append_vertex(u, child_p)
    }

    // Drop any partition that became completely empty after moving neighbors out
    for ti = 0; ti < touched_parts.length(); ti = ti + 1 {
      let p = touched_parts[ti]
      if p_head[p] == -1 {
        unlink_part(p)
      }
    }
  }

  let peo = Array::make(n, 0)
  let peo_rank = Array::make(n, 0)
  for i = 0; i < n; i = i + 1 {
    let v = order[n - 1 - i]
    peo[i] = v
    peo_rank[v] = i
  }

  { order, pos, peo, peo_rank, refinements }
}
