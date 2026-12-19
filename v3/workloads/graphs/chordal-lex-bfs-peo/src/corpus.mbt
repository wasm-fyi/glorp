// ============================================================================
// Deterministic Chordal & Non-Chordal Graph Corpus
// ============================================================================

priv struct Lcg {
  mut state : UInt64
}

fn Lcg::new(seed : UInt64) -> Lcg {
  { state: seed }
}

fn Lcg::next(self : Lcg) -> UInt64 {
  self.state = self.state * 6364136223846793005UL + 1442695040888963407UL
  self.state
}

fn Lcg::next_int(self : Lcg, bound : Int) -> Int {
  ((self.next() >> 32) % bound.to_uint64()).to_int()
}

/// Builds a k-tree of `n` vertices (guaranteed chordal with omega = k + 1).
fn build_k_tree(name : String, n : Int, k : Int, seed : UInt64) -> SimpleGraph {
  let gb = GraphBuilder::new(name, n, true)
  let rng = Lcg::new(seed)
  let cliques : Array[Array[Int]] = []

  let init : Array[Int] = []
  for i = 0; i <= k && i < n; i = i + 1 {
    init.push(i)
  }
  gb.add_clique(init)
  cliques.push(init)

  for v = k + 1; v < n; v = v + 1 {
    let base = cliques[rng.next_int(cliques.length())]
    // Pick k vertices of `base` (drop one position)
    let drop = rng.next_int(base.length())
    let new_clique : Array[Int] = [v]
    for i = 0; i < base.length(); i = i + 1 {
      if i != drop {
        gb.add_edge(v, base[i])
        new_clique.push(base[i])
      }
    }
    cliques.push(new_clique)
  }
  gb.build()
}

/// Builds an interval intersection graph (every interval graph is chordal).
fn build_interval_graph(
  name : String,
  n : Int,
  span : Int,
  seed : UInt64,
) -> SimpleGraph {
  let gb = GraphBuilder::new(name, n, true)
  let rng = Lcg::new(seed)
  let starts = Array::make(n, 0)
  let ends = Array::make(n, 0)
  for i = 0; i < n; i = i + 1 {
    let a = rng.next_int(span)
    let len = 1 + rng.next_int(span / 4 + 2)
    starts[i] = a
    ends[i] = a + len
  }
  for i = 0; i < n; i = i + 1 {
    for j = i + 1; j < n; j = j + 1 {
      if starts[i] <= ends[j] && starts[j] <= ends[i] {
        gb.add_edge(i, j)
      }
    }
  }
  gb.build()
}

/// Builds a split graph (clique K_c + independent set I_s, always chordal).
fn build_split_graph(
  name : String,
  clique_sz : Int,
  ind_sz : Int,
  seed : UInt64,
) -> SimpleGraph {
  let n = clique_sz + ind_sz
  let gb = GraphBuilder::new(name, n, true)
  let rng = Lcg::new(seed)
  for i = 0; i < clique_sz; i = i + 1 {
    for j = i + 1; j < clique_sz; j = j + 1 {
      gb.add_edge(i, j)
    }
  }
  for u = clique_sz; u < n; u = u + 1 {
    let deg = 2 + rng.next_int(clique_sz / 2 + 1)
    for _d = 0; _d < deg; _d = _d + 1 {
      let c = rng.next_int(clique_sz)
      gb.add_edge(u, c)
    }
  }
  gb.build()
}

/// Builds a triangulated R x C planar mesh (chordalized into diagonal triangles).
fn build_triangulated_grid(name : String, rows : Int, cols : Int) -> SimpleGraph {
  let n = rows * cols
  // A triangulated 2xC strip is chordal (outerplanar fan/ladder);
  // for rows > 2 a triangulated grid contains induced chordless 4-cycles around interior vertices!
  let is_chordal = rows <= 2 || cols <= 2
  let gb = GraphBuilder::new(name, n, is_chordal)
  for r = 0; r < rows; r = r + 1 {
    for c = 0; c < cols; c = c + 1 {
      let u = r * cols + c
      if c + 1 < cols {
        gb.add_edge(u, r * cols + c + 1)
      }
      if r + 1 < rows {
        gb.add_edge(u, (r + 1) * cols + c)
      }
      if r + 1 < rows && c + 1 < cols {
        gb.add_edge(u, (r + 1) * cols + c + 1)
      }
    }
  }
  gb.build()
}

/// Builds a non-chordal graph by taking a chordal spine and attaching an induced cycle C_k (k >= 4).
fn build_hole_injected_graph(
  name : String,
  tree_n : Int,
  hole_len : Int,
  seed : UInt64,
) -> SimpleGraph {
  let total = tree_n + hole_len
  let gb = GraphBuilder::new(name, total, false)
  let rng = Lcg::new(seed)
  // Chordal 2-tree on 0..tree_n-1
  gb.add_clique([0, 1, 2])
  for v = 3; v < tree_n; v = v + 1 {
    let a = rng.next_int(v)
    let b = (a + 1) % v
    gb.add_edge(v, a)
    gb.add_edge(v, b)
  }
  // Induced chordless cycle on tree_n .. total-1
  for i = 0; i < hole_len; i = i + 1 {
    let u = tree_n + i
    let v = tree_n + (i + 1) % hole_len
    gb.add_edge(u, v)
  }
  // Attach single bridge edge to keep graph connected without adding chords to the hole
  gb.add_edge(0, tree_n)
  gb.build()
}

/// Builds the Petersen graph (10 vertices, girth 5 -> non-chordal).
fn build_petersen() -> SimpleGraph {
  let gb = GraphBuilder::new("petersen", 10, false)
  for i = 0; i < 5; i = i + 1 {
    gb.add_edge(i, (i + 1) % 5)
    gb.add_edge(i, i + 5)
    gb.add_edge(5 + i, 5 + (i + 2) % 5)
  }
  gb.build()
}

fn build_corpus() -> Array[SimpleGraph] {
  [
    build_k_tree("3tree_120", 120, 3, 0x1020304050607081UL),
    build_k_tree("5tree_180", 180, 5, 0x2233445566778899UL),
    build_interval_graph("interval_160", 160, 240, 0xabcdef0123456789UL),
    build_interval_graph("interval_220", 220, 320, 0x9988776655443322UL),
    build_split_graph("split_40_90", 40, 90, 0x4242424213371337UL),
    build_triangulated_grid("strip_2x100", 2, 100),
    build_triangulated_grid("mesh_14x14_nonchordal", 14, 14),
    build_hole_injected_graph("hole_c5_attached", 110, 5, 0xdeadbeefcafebabeUL),
    build_hole_injected_graph("hole_c7_attached", 140, 7, 0xfeedface12345678UL),
    build_petersen(),
  ]
}
