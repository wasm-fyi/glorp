pub fn build_edges(pools : Array[Pool]) -> Array[SwapEdge] {
  let edges : Array[SwapEdge] = []
  for p_idx = 0; p_idx < pools.length(); p_idx = p_idx + 1 {
    let p = pools[p_idx]
    for i = 0; i < p.n_coins; i = i + 1 {
      for j = 0; j < p.n_coins; j = j + 1 {
        if i != j {
          let rate = pool_spot_rate(p, i, j)
          if rate > 1.0e-12 {
            edges.push({
              from_tok: p.tokens[i],
              to_tok: p.tokens[j],
              pool_idx: p_idx,
              in_coin: i,
              out_coin: j,
              spot_rate: rate,
              neg_log_rate: -@math.ln(rate),
            })
          }
        }
      }
    }
  }
  edges
}

// SPFA negative-cycle detector over the token liquidity graph using @deque.Deque
pub fn count_spfa_negative_cycles(num_tokens : Int, edges : Array[SwapEdge]) -> Int {
  let adj : Array[Array[Int]] = Array::makei(num_tokens, fn(_) { [] })
  for i = 0; i < edges.length(); i = i + 1 {
    adj[edges[i].from_tok].push(i)
  }

  let dist = Array::make(num_tokens, 0.0)
  let relax_cnt = Array::make(num_tokens, 0)
  let in_q = Array::make(num_tokens, true)
  let q : @deque.Deque[Int] = @deque.Deque::from_array([])
  for t = 0; t < num_tokens; t = t + 1 {
    q.push_back(t)
  }

  let mut neg_cycles = 0
  let mut steps = 0
  let max_steps = num_tokens * num_tokens * 4

  while !q.is_empty() && steps < max_steps {
    steps += 1
    let u = q.pop_front().unwrap()
    in_q[u] = false
    let u_edges = adj[u]
    for k = 0; k < u_edges.length(); k = k + 1 {
      let e = edges[u_edges[k]]
      let cand = dist[u] + e.neg_log_rate
      if cand + 1.0e-9 < dist[e.to_tok] {
        dist[e.to_tok] = cand
        relax_cnt[e.to_tok] = relax_cnt[u] + 1
        if relax_cnt[e.to_tok] >= num_tokens {
          neg_cycles += 1
          relax_cnt[e.to_tok] = 0
        }
        if !in_q[e.to_tok] {
          q.push_back(e.to_tok)
          in_q[e.to_tok] = true
        }
      }
    }
  }
  neg_cycles
}

fn dfs_cycles(
  start_tok : Int,
  curr_tok : Int,
  max_hops : Int,
  adj : Array[Array[Int]],
  edges : Array[SwapEdge],
  used_pools : Array[Bool],
  path : Array[Int],
  gain : Double,
  out : Array[ArbCycle]
) -> Unit {
  let depth = path.length()
  if depth >= 2 && curr_tok == start_tok {
    if gain > 1.0005 {
      out.push({
        start_tok,
        edge_indices: path.copy(),
        spot_gain: gain,
      })
    }
    return
  }
  if depth >= max_hops {
    return
  }
  let e_list = adj[curr_tok]
  for k = 0; k < e_list.length(); k = k + 1 {
    let e_idx = e_list[k]
    let e = edges[e_idx]
    if !used_pools[e.pool_idx] {
      // Avoid revisiting intermediate tokens (simple cycle)
      let mut visited = false
      if e.to_tok != start_tok {
        for p = 0; p < path.length(); p = p + 1 {
          if edges[path[p]].to_tok == e.to_tok || edges[path[p]].from_tok == e.to_tok {
            visited = true
            break
          }
        }
      }
      if !visited {
        let next_gain = gain * e.spot_rate
        used_pools[e.pool_idx] = true
        path.push(e_idx)
        dfs_cycles(start_tok, e.to_tok, max_hops, adj, edges, used_pools, path, next_gain, out)
        ignore(path.pop())
        used_pools[e.pool_idx] = false
      }
    }
  }
}

pub fn enumerate_profitable_cycles(
  num_tokens : Int,
  num_pools : Int,
  edges : Array[SwapEdge],
  anchors : Array[Int],
  max_hops : Int
) -> Array[ArbCycle] {
  let adj : Array[Array[Int]] = Array::makei(num_tokens, fn(_) { [] })
  for i = 0; i < edges.length(); i = i + 1 {
    adj[edges[i].from_tok].push(i)
  }
  let found : Array[ArbCycle] = []
  let used_pools = Array::make(num_pools, false)
  let path : Array[Int] = []

  for a = 0; a < anchors.length(); a = a + 1 {
    let st = anchors[a]
    dfs_cycles(st, st, max_hops, adj, edges, used_pools, path, 1.0, found)
  }

  // Sort descending by spot_gain
  found.sort_by(fn(a, b) {
    if a.spot_gain > b.spot_gain { -1 }
    else if a.spot_gain < b.spot_gain { 1 }
    else { 0 }
  })
  found
}
