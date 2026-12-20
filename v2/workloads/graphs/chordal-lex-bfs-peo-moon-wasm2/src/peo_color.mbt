// ============================================================================
// Linear O(V + E) PEO Verification, Exact Coloring & Max Clique Extraction
// ============================================================================

priv struct ChordalAudit {
  is_chordal : Bool
  witness_v : Int
  witness_w : Int
  witness_u : Int
  chromatic_number : Int
  omega : Int
  colors : Array[Int]
  max_clique : Array[Int]
  follower_checks : Int
}

/// Verifies whether `lex.peo` is a Perfect Elimination Ordering in O(V + E)
/// time using batched follower-neighbor queries, and if chordal computes
/// exact optimal coloring (`chi == omega`) and extracts a maximum clique.
fn verify_peo_and_color(g : SimpleGraph, lex : LexBfsResult) -> ChordalAudit {
  let n = g.n
  // For each vertex v, collect its later neighbors in PEO (i.e. earlier in lex.order:
  // pos[u] < pos[v]), identify w with maximum pos[w] (earliest in PEO among later neighbors),
  // and enqueue checks (v, u) on bucket[w] for all u != w.
  let queries : Array[Array[(Int, Int)]] = Array::makei(n, fn(_) { [] })
  let best_nbr = Array::make(n, -1)
  let later_deg = Array::make(n, 0)
  let mut follower_checks = 0

  for v = 0; v < n; v = v + 1 {
    let pv = lex.pos[v]
    let nbrs = g.adj[v]
    let mut w = -1
    let mut w_pos = -1
    let mut cnt = 0
    for i = 0; i < nbrs.length(); i = i + 1 {
      let u = nbrs[i]
      let pu = lex.pos[u]
      if pu < pv {
        cnt = cnt + 1
        if pu > w_pos {
          w_pos = pu
          w = u
        }
      }
    }
    best_nbr[v] = w
    later_deg[v] = cnt
    if w != -1 {
      for i = 0; i < nbrs.length(); i = i + 1 {
        let u = nbrs[i]
        if lex.pos[u] < pv && u != w {
          queries[w].push((v, u))
          follower_checks = follower_checks + 1
        }
      }
    }
  }

  let adj_stamp = Array::make(n, -1)
  let mut is_chordal = true
  let mut witness_v = -1
  let mut witness_w = -1
  let mut witness_u = -1

  for w = 0; w < n; w = w + 1 {
    let qs = queries[w]
    if qs.is_empty() {
      continue
    }
    let wnbrs = g.adj[w]
    for i = 0; i < wnbrs.length(); i = i + 1 {
      adj_stamp[wnbrs[i]] = w
    }
    for qi = 0; qi < qs.length(); qi = qi + 1 {
      let (v, u) = qs[qi]
      if adj_stamp[u] != w {
        is_chordal = false
        witness_v = v
        witness_w = w
        witness_u = u
        break
      }
    }
    if !is_chordal {
      break
    }
  }

  // Greedy coloring in Lex-BFS order (reverse PEO):
  // Optimal when G is chordal, and produces a valid upper bound otherwise.
  let colors = Array::make(n, -1)
  let used_color = Array::make(n + 1, -1)
  let mut max_color = 0

  for step = 0; step < n; step = step + 1 {
    let v = lex.order[step]
    let nbrs = g.adj[v]
    for i = 0; i < nbrs.length(); i = i + 1 {
      let c = colors[nbrs[i]]
      if c >= 0 {
        used_color[c] = step
      }
    }
    let mut chosen = 0
    while used_color[chosen] == step {
      chosen = chosen + 1
    }
    colors[v] = chosen
    if chosen + 1 > max_color {
      max_color = chosen + 1
    }
  }

  // Verify proper coloring on every edge
  for u = 0; u < n; u = u + 1 {
    let nbrs = g.adj[u]
    for i = 0; i < nbrs.length(); i = i + 1 {
      let v = nbrs[i]
      if colors[u] == colors[v] || colors[u] < 0 {
        abort("improper vertex coloring produced")
      }
    }
  }

  let mut omega = 0
  let max_clique : Array[Int] = []
  if is_chordal && n > 0 {
    // In a chordal graph, every vertex v together with its later-in-PEO neighbors
    // forms a clique, and the maximum such clique equals the graph's clique number!
    let mut best_v = lex.order[0]
    for v = 0; v < n; v = v + 1 {
      if later_deg[v] + 1 > omega {
        omega = later_deg[v] + 1
        best_v = v
      }
    }
    max_clique.push(best_v)
    let nbrs = g.adj[best_v]
    let pv = lex.pos[best_v]
    for i = 0; i < nbrs.length(); i = i + 1 {
      let u = nbrs[i]
      if lex.pos[u] < pv {
        max_clique.push(u)
      }
    }
    if max_clique.length() != omega || omega != max_color {
      abort("chordal strong duality chi(G) == omega(G) violated")
    }
    // Verify pairwise adjacency of extracted maximum clique
    let in_clique = Array::make(n, false)
    for i = 0; i < max_clique.length(); i = i + 1 {
      in_clique[max_clique[i]] = true
    }
    for i = 0; i < max_clique.length(); i = i + 1 {
      let x = max_clique[i]
      let xnbrs = g.adj[x]
      let mut hits = 0
      for j = 0; j < xnbrs.length(); j = j + 1 {
        if in_clique[xnbrs[j]] {
          hits = hits + 1
        }
      }
      if hits != max_clique.length() - 1 {
        abort("extracted max clique is not a valid clique")
      }
    }
  }

  {
    is_chordal,
    witness_v,
    witness_w,
    witness_u,
    chromatic_number: max_color,
    omega,
    colors,
    max_clique,
    follower_checks,
  }
}
