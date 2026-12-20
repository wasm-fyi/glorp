pub fn build_petersen(tag : Int) -> Graph {
  let g = Graph::new(10, tag)
  for i = 0; i < 5; i = i + 1 {
    g.add_edge(i, (i + 1) % 5)
    g.add_edge(i, i + 5)
    g.add_edge(5 + i, 5 + (i + 2) % 5)
  }
  g
}

pub fn build_hypercube(dim : Int, tag : Int) -> Graph {
  let n = 1 << dim
  let g = Graph::new(n, tag)
  for u = 0; u < n; u = u + 1 {
    for b = 0; b < dim; b = b + 1 {
      let v = u ^ (1 << b)
      if u < v {
        g.add_edge(u, v)
      }
    }
  }
  g
}

pub fn build_complete_bipartite(a : Int, b : Int, tag : Int) -> Graph {
  let g = Graph::new(a + b, tag)
  for i = 0; i < a; i = i + 1 {
    for j = 0; j < b; j = j + 1 {
      g.add_edge(i, a + j)
    }
  }
  g
}

// Frucht graph: smallest 3-regular graph with trivial automorphism group (n=12, |Aut|=1)
pub fn build_frucht(tag : Int) -> Graph {
  let g = Graph::new(12, tag)
  let edges = [
    (0, 1), (1, 2), (2, 3), (3, 4), (4, 5), (5, 6), (6, 0),
    (0, 7), (1, 7), (2, 8), (3, 8), (4, 9), (5, 10), (6, 10),
    (7, 11), (8, 9), (9, 11), (10, 11),
  ]
  for i = 0; i < edges.length(); i = i + 1 {
    let (u, v) = edges[i]
    g.add_edge(u, v)
  }
  g
}

// Generalized Petersen graph GP(n_ring, k)
pub fn build_gen_petersen(ring : Int, step : Int, tag : Int) -> Graph {
  let g = Graph::new(2 * ring, tag)
  for i = 0; i < ring; i = i + 1 {
    g.add_edge(i, (i + 1) % ring)
    g.add_edge(i, ring + i)
    g.add_edge(ring + i, ring + (i + step) % ring)
  }
  g
}

// Paley graph for prime p == 1 (mod 4)
pub fn build_paley(p : Int, tag : Int) -> Graph {
  let g = Graph::new(p, tag)
  let is_qr = Array::make(p, false)
  for x = 1; x < p; x = x + 1 {
    is_qr[(x * x) % p] = true
  }
  for u = 0; u < p; u = u + 1 {
    for v = u + 1; v < p; v = v + 1 {
      let diff = (v - u + p) % p
      if is_qr[diff] {
        g.add_edge(u, v)
      }
    }
  }
  g
}

// Crown graph S_k: K_{k,k} minus perfect matching
pub fn build_crown(k : Int, tag : Int) -> Graph {
  let g = Graph::new(2 * k, tag)
  for i = 0; i < k; i = i + 1 {
    for j = 0; j < k; j = j + 1 {
      if i != j {
        g.add_edge(i, k + j)
      }
    }
  }
  g
}

// Deterministic Fisher-Yates permutation using SplitMix64
pub fn make_perm(n : Int, seed : UInt64) -> Array[Int] {
  let p = Array::makei(n, fn(i) { i })
  let mut st = seed
  for i = n - 1; i > 0; i = i - 1 {
    st = mix64(st)
    let j = (st % (i + 1).to_uint64()).to_int()
    let tmp = p[i]
    p[i] = p[j]
    p[j] = tmp
  }
  p
}

// Asymmetric subdivided grid + chords graph (medium/large n)
pub fn build_asymmetric_mesh(rows : Int, cols : Int, tag : Int) -> Graph {
  let n = rows * cols
  let g = Graph::new(n, tag)
  for r = 0; r < rows; r = r + 1 {
    for c = 0; c < cols; c = c + 1 {
      let u = r * cols + c
      if c + 1 < cols {
        g.add_edge(u, u + 1)
      }
      if r + 1 < rows {
        g.add_edge(u, u + cols)
      }
      if (r + 2 * c) % 3 == 0 && r + 1 < rows && c + 1 < cols {
        g.add_edge(u, u + cols + 1)
      }
    }
  }
  // Break symmetry explicitly
  g.add_edge(0, n - 1)
  if n > 4 {
    g.add_edge(1, n - 2)
  }
  g
}
