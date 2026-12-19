// Coarsest-level peripheral-node BFS region-growing bisection & edge-to-vertex separator conversion

/// BFS from start vertex returning multi-value (farthest_vertex, max_dist) using @deque.Deque
fn bfs_farthest(g : CsrGraph, start : Int) -> (Int, Int) {
  let n = g.n
  let dist = Array::make(n, -1)
  let q : @deque.Deque[Int] = @deque.Deque([], capacity=n)
  dist[start] = 0
  q.push_back(start)

  let mut far_v = start
  let mut max_d = 0
  while !q.is_empty() {
    match q.pop_front() {
      Some(u) => {
        let du = dist[u]
        if du > max_d {
          max_d = du
          far_v = u
        }
        for e = g.xadj[u]; e < g.xadj[u + 1]; e = e + 1 {
          let v = g.adjncy[e]
          if dist[v] == -1 {
            dist[v] = du + 1
            q.push_back(v)
          }
        }
      }
      None => break
    }
  }
  (far_v, max_d)
}

/// Single-start BFS region-growing bisection returning multi-value (part_01, edge_cut_weight)
fn grow_bisection_from(g : CsrGraph, seed : Int) -> (Array[Int], Int) {
  let n = g.n
  let part = Array::make(n, 1)
  let visited = Array::make(n, false)
  let target_w = g.total_vwgt / 2
  let mut w0 = 0

  let q : @deque.Deque[Int] = @deque.Deque([], capacity=n)
  visited[seed] = true
  q.push_back(seed)

  let mut scan = 0
  while w0 < target_w {
    if q.is_empty() {
      // Disconnected component fallback
      while scan < n && visited[scan] {
        scan = scan + 1
      }
      if scan >= n {
        break
      }
      visited[scan] = true
      q.push_back(scan)
    }
    match q.pop_front() {
      Some(u) => {
        part[u] = 0
        w0 = w0 + g.vwgt[u]
        for e = g.xadj[u]; e < g.xadj[u + 1]; e = e + 1 {
          let v = g.adjncy[e]
          if !visited[v] {
            visited[v] = true
            q.push_back(v)
          }
        }
      }
      None => break
    }
  }

  let mut cut = 0
  for u = 0; u < n; u = u + 1 {
    if part[u] == 0 {
      for e = g.xadj[u]; e < g.xadj[u + 1]; e = e + 1 {
        if part[g.adjncy[e]] == 1 {
          cut = cut + g.adjwgt[e]
        }
      }
    }
  }
  (part, cut)
}

/// Multi-start pseudo-peripheral bisection followed by greedy minimum-weight vertex separator cover
pub fn initial_vertex_separator(
  g : CsrGraph,
  rng : Ref[UInt64],
) -> Array[Int] {
  let n = g.n
  if n <= 2 {
    let p = Array::make(n, 2)
    return p
  }

  // Try 4 starts: pseudo-peripheral from 0, opposite peripheral, and 2 deterministic random starts
  let (p1, _d1) = bfs_farthest(g, 0)
  let (p2, _d2) = bfs_farthest(g, p1)
  let s3 = (splitmix64(rng) % n.to_uint64()).to_int()
  let (p3, _d3) = bfs_farthest(g, s3)
  let seeds = [p1, p2, p3, n / 2]

  let mut best_part = Array::make(n, 1)
  let mut best_cut = 1_000_000_000
  for k = 0; k < seeds.length(); k = k + 1 {
    let (cand, cut) = grow_bisection_from(g, seeds[k])
    if cut < best_cut {
      best_cut = cut
      best_part = cand
    }
  }

  // Convert edge separator into a valid vertex separator (0 = Part0, 1 = Part1, 2 = Sep)
  // Greedily pick boundary vertex maximizing (cut_degree / vwgt) to cover all cross edges
  let cross_deg = Array::make(n, 0)
  let mut remaining_cross = 0
  for u = 0; u < n; u = u + 1 {
    let pu = best_part[u]
    for e = g.xadj[u]; e < g.xadj[u + 1]; e = e + 1 {
      let v = g.adjncy[e]
      if best_part[v] != pu {
        cross_deg[u] = cross_deg[u] + 1
        if u < v {
          remaining_cross = remaining_cross + 1
        }
      }
    }
  }

  while remaining_cross > 0 {
    let mut best_u = -1
    let mut best_num = -1
    let mut best_den = 1
    for u = 0; u < n; u = u + 1 {
      if best_part[u] != 2 && cross_deg[u] > 0 {
        let num = cross_deg[u]
        let den = g.vwgt[u]
        // Compare num/den > best_num/best_den via cross-multiplication
        if best_u < 0 || num * best_den > best_num * den {
          best_u = u
          best_num = num
          best_den = den
        }
      }
    }
    if best_u < 0 {
      break
    }
    let old_p = best_part[best_u]
    best_part[best_u] = 2
    cross_deg[best_u] = 0
    for e = g.xadj[best_u]; e < g.xadj[best_u + 1]; e = e + 1 {
      let v = g.adjncy[e]
      if best_part[v] == 1 - old_p {
        cross_deg[v] = cross_deg[v] - 1
        remaining_cross = remaining_cross - 1
      }
    }
  }

  best_part
}
