// ============================================================================
// Sparse Undirected Weighted Graph & Deterministic Corpus
// ============================================================================

priv struct Graph {
  n : Int
  adj : Array[Array[Int]]
  adj_mat : Array[Array[Bool]]
  weights : Array[Int]
}

fn Graph::new(n : Int, seed : UInt64) -> Graph {
  let adj : Array[Array[Int]] = Array::makei(n, fn(_) { [] })
  let adj_mat : Array[Array[Bool]] = Array::makei(n, fn(_) {
    Array::make(n, false)
  })
  let weights : Array[Int] = Array::make(n, 0)
  let mut rng = seed
  for i = 0; i < n; i = i + 1 {
    rng = rng * 6364136223846793005UL + 1442695040888963407UL
    weights[i] = 5 + ((rng >> 32) % 45UL).to_int()
  }
  { n, adj, adj_mat, weights }
}

fn Graph::add_edge(self : Graph, u : Int, v : Int) -> Unit {
  if u == v || u < 0 || v < 0 || u >= self.n || v >= self.n {
    return
  }
  if self.adj_mat[u][v] {
    return
  }
  self.adj_mat[u][v] = true
  self.adj_mat[v][u] = true
  self.adj[u].push(v)
  self.adj[v].push(u)
}

fn Graph::edge_count(self : Graph) -> Int {
  let mut deg_sum = 0
  for i = 0; i < self.n; i = i + 1 {
    deg_sum = deg_sum + self.adj[i].length()
  }
  deg_sum / 2
}

fn make_grid(rows : Int, cols : Int, add_diags : Bool, seed : UInt64) -> Graph {
  let g = Graph::new(rows * cols, seed)
  for r = 0; r < rows; r = r + 1 {
    for c = 0; c < cols; c = c + 1 {
      let u = r * cols + c
      if r + 1 < rows {
        g.add_edge(u, (r + 1) * cols + c)
      }
      if c + 1 < cols {
        g.add_edge(u, r * cols + (c + 1))
      }
      if add_diags && r + 1 < rows && c + 1 < cols && ((r + c) % 2 == 0) {
        g.add_edge(u, (r + 1) * cols + (c + 1))
      }
    }
  }
  g
}

fn make_petersen(seed : UInt64) -> Graph {
  let g = Graph::new(10, seed)
  for i = 0; i < 5; i = i + 1 {
    g.add_edge(i, (i + 1) % 5)
    g.add_edge(i, i + 5)
    g.add_edge(i + 5, ((i + 2) % 5) + 5)
  }
  g
}

fn make_halin_wheel(n_outer : Int, seed : UInt64) -> Graph {
  // Center + inner ring + outer cycle with chord links
  let n = 1 + n_outer * 2
  let g = Graph::new(n, seed)
  for i = 0; i < n_outer; i = i + 1 {
    let inner = 1 + i
    let outer = 1 + n_outer + i
    g.add_edge(0, inner)
    g.add_edge(inner, outer)
    g.add_edge(outer, 1 + n_outer + ((i + 1) % n_outer))
    if i % 2 == 0 {
      g.add_edge(inner, 1 + n_outer + ((i + 1) % n_outer))
    }
  }
  g
}

fn make_partial_ktree(n : Int, k : Int, seed : UInt64) -> Graph {
  let g = Graph::new(n, seed)
  // Initial k-clique
  for i = 0; i <= k; i = i + 1 {
    for j = i + 1; j <= k; j = j + 1 {
      g.add_edge(i, j)
    }
  }
  let mut rng = seed ^ 0x9E3779B97F4A7C15UL
  let cliques : Array[Array[Int]] = []
  let first_c : Array[Int] = []
  for i = 0; i <= k; i = i + 1 {
    first_c.push(i)
  }
  cliques.push(first_c)
  for v = k + 1; v < n; v = v + 1 {
    rng = rng * 6364136223846793005UL + 1442695040888963407UL
    let base_idx = ((rng >> 32) % cliques.length().to_uint64()).to_int()
    let base = cliques[base_idx]
    rng = rng * 6364136223846793005UL + 1442695040888963407UL
    let skip = ((rng >> 32) % base.length().to_uint64()).to_int()
    let new_c : Array[Int] = [v]
    for i = 0; i < base.length(); i = i + 1 {
      if i != skip {
        new_c.push(base[i])
        // Drop one edge deterministically to make it a partial k-tree
        if (v + i) % 5 != 0 {
          g.add_edge(v, base[i])
        }
      }
    }
    cliques.push(new_c)
  }
  g
}

fn make_ring_of_cliques(num_cliques : Int, clique_sz : Int, seed : UInt64) -> Graph {
  let n = num_cliques * clique_sz
  let g = Graph::new(n, seed)
  for c = 0; c < num_cliques; c = c + 1 {
    let base = c * clique_sz
    for i = 0; i < clique_sz; i = i + 1 {
      for j = i + 1; j < clique_sz; j = j + 1 {
        g.add_edge(base + i, base + j)
      }
    }
    let next_base = ((c + 1) % num_cliques) * clique_sz
    g.add_edge(base + clique_sz - 1, next_base)
    g.add_edge(base + clique_sz - 2, next_base + 1)
  }
  g
}

fn make_cactus_chords(n : Int, seed : UInt64) -> Graph {
  let g = Graph::new(n, seed)
  for i = 0; i < n; i = i + 1 {
    g.add_edge(i, (i + 1) % n)
  }
  let mut rng = seed ^ 0xA5A5A5A5A5A5A5A5UL
  for i = 0; i < n; i = i + 3 {
    rng = rng * 6364136223846793005UL + 1442695040888963407UL
    let jump = 2 + ((rng >> 32) % 4UL).to_int()
    g.add_edge(i, (i + jump) % n)
  }
  g
}

fn build_corpus() -> Array[Graph] {
  [
    make_grid(3, 5, false, 0x10101UL),
    make_petersen(0x20202UL),
    make_halin_wheel(7, 0x30303UL),
    make_partial_ktree(18, 3, 0x40404UL),
    make_ring_of_cliques(4, 4, 0x50505UL),
    make_cactus_chords(18, 0x60606UL),
    make_grid(4, 4, true, 0x70707UL),
    make_partial_ktree(22, 4, 0x80808UL),
  ]
}
