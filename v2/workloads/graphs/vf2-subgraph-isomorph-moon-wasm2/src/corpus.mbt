// ============================================================================
// Pattern & Target Graph Corpus (Molecules, Control-Flow DAGs, Motif Networks)
// ============================================================================

priv struct MatchTask {
  pattern : LabeledGraph
  target : LabeledGraph
  expect_induced_nonzero : Bool
  expect_mono_nonzero : Bool
}

fn build_molecule_target(n : Int, seed : UInt64) -> LabeledGraph {
  // Atom types: 0=C, 1=N, 2=O; bond types: 0=single, 1=double, 2=aromatic
  let mut rng = seed
  let labels : Array[Int] = Array::makei(n, fn(i) {
    if i % 6 < 4 {
      0
    } else if i % 6 == 4 {
      1
    } else {
      2
    }
  })
  let g = LabeledGraph::new(n, false, labels)
  let mut base = 0
  while base + 6 <= n {
    for k = 0; k < 6; k = k + 1 {
      g.add_edge(base + k, base + ((k + 1) % 6), 2)
    }
    if base >= 6 {
      // Link N (base-2) to C (base) with single bond
      g.add_edge(base - 2, base, 0)
    }
    base = base + 6
  }
  for i = 0; i < n; i = i + 1 {
    rng = rng * 6364136223846793005UL + 1442695040888963407UL
    if i + 8 < n && ((rng >> 32) % 4UL) == 0UL {
      g.add_edge(i, i + 8, ((rng >> 40) % 2UL).to_int())
    }
  }
  g
}

fn build_aromatic_amide_pattern() -> LabeledGraph {
  // 6-ring (C,C,C,C,N,O) with aromatic bonds + single-bonded C substituent on N
  let labels = [0, 0, 0, 0, 1, 2, 0]
  let g = LabeledGraph::new(7, false, labels)
  g.add_edge(0, 1, 2)
  g.add_edge(1, 2, 2)
  g.add_edge(2, 3, 2)
  g.add_edge(3, 4, 2)
  g.add_edge(4, 5, 2)
  g.add_edge(5, 0, 2)
  g.add_edge(4, 6, 0)
  g
}

fn build_cfg_target(n : Int, seed : UInt64) -> LabeledGraph {
  // Node labels: 0=Block, 1=Branch, 2=LoopHeader, 3=Call
  // Edge labels: 0=fallthrough, 1=branch_true, 2=backedge
  let mut rng = seed
  let labels = Array::makei(n, fn(i) {
    let m = i % 5
    if m == 0 {
      2
    } else if m == 1 {
      1
    } else if m == 3 {
      3
    } else {
      0
    }
  })
  let g = LabeledGraph::new(n, true, labels)
  for i = 0; i < n - 1; i = i + 1 {
    if i % 10 != 2 {
      g.add_edge(i, i + 1, 0)
    }
    if labels[i] == 1 && i + 2 < n {
      // Branch true goes to Call (i+2)
      g.add_edge(i, i + 2, 1)
    }
    if labels[i] == 0 && i + 2 < n && (i % 5 == 2) {
      // Fallthrough block joins Call->PostBlock at i+2
      g.add_edge(i, i + 2, 0)
    }
    rng = rng * 6364136223846793005UL + 1442695040888963407UL
    if i >= 4 && labels[i - 4] == 2 && (i % 10 == 9) && ((rng >> 32) % 2UL) == 0UL {
      g.add_edge(i, i - 4, 2)
    }
  }
  g
}

fn build_diamond_loop_pattern() -> LabeledGraph {
  // LoopHeader(2) -> Branch(1) -> {Block(0), Call(3)} -> Block(0)
  let labels = [2, 1, 0, 3, 0]
  let g = LabeledGraph::new(5, true, labels)
  g.add_edge(0, 1, 0)
  g.add_edge(1, 2, 0)
  g.add_edge(1, 3, 1)
  g.add_edge(2, 4, 0)
  g.add_edge(3, 4, 0)
  g
}

fn build_sparse_diamond_mono_pattern() -> LabeledGraph {
  // 4-cycle without chord: matches as monomorphism inside chordal K4, not induced
  let labels = [0, 0, 0, 0]
  let g = LabeledGraph::new(4, false, labels)
  g.add_edge(0, 1, 0)
  g.add_edge(1, 2, 0)
  g.add_edge(2, 3, 0)
  g.add_edge(3, 0, 0)
  g
}

fn build_clique_with_chords_target(n : Int, seed : UInt64) -> LabeledGraph {
  let labels = Array::make(n, 0)
  let g = LabeledGraph::new(n, false, labels)
  let mut rng = seed
  let mut i = 0
  while i + 4 <= n {
    for a = 0; a < 4; a = a + 1 {
      for b = a + 1; b < 4; b = b + 1 {
        g.add_edge(i + a, i + b, 0)
      }
    }
    if i >= 4 {
      g.add_edge(i - 1, i, 0)
    }
    i = i + 4
  }
  for k = 0; k < n; k = k + 2 {
    rng = rng * 6364136223846793005UL + 1442695040888963407UL
    let j = (k + 3) % n
    g.add_edge(k, j, 0)
  }
  g
}

fn build_ppi_motif_target(n : Int, seed : UInt64) -> LabeledGraph {
  // Directed protein-interaction network with 3 families (0,1,2) and 2 edge types (0,1)
  let mut rng = seed
  let labels = Array::makei(n, fn(i) { (i + 1) % 3 })
  let g = LabeledGraph::new(n, true, labels)
  // Embed feed-forward loops: i(1) -> i+1(2) -> i+2(0) -> i+3(1) plus shortcut i -> i+2
  for i = 0; i + 3 < n; i = i + 3 {
    g.add_edge(i, i + 1, 0)
    g.add_edge(i, i + 2, 1)
    g.add_edge(i + 1, i + 2, 0)
    g.add_edge(i + 2, i + 3, 1)
  }
  for step = 0; step < n * 2; step = step + 1 {
    rng = rng * 6364136223846793005UL + 1442695040888963407UL
    let u = ((rng >> 32) % n.to_uint64()).to_int()
    rng = rng * 6364136223846793005UL + 1442695040888963407UL
    let v = ((rng >> 32) % n.to_uint64()).to_int()
    let el = ((rng >> 48) % 2UL).to_int()
    g.add_edge(u, v, el)
  }
  g
}

fn build_ffl_pattern() -> LabeledGraph {
  let labels = [1, 2, 0, 1]
  let g = LabeledGraph::new(4, true, labels)
  g.add_edge(0, 1, 0)
  g.add_edge(0, 2, 1)
  g.add_edge(1, 2, 0)
  g.add_edge(2, 3, 1)
  g
}

fn build_impossible_pattern() -> LabeledGraph {
  let labels = [0, 1, 9, 0]
  let g = LabeledGraph::new(4, false, labels)
  g.add_edge(0, 1, 0)
  g.add_edge(1, 2, 0)
  g.add_edge(2, 3, 0)
  g
}

fn build_corpus() -> Array[MatchTask] {
  [
    {
      pattern: build_aromatic_amide_pattern(),
      target: build_molecule_target(36, 0x12345678UL),
      expect_induced_nonzero: true,
      expect_mono_nonzero: true,
    },
    {
      pattern: build_aromatic_amide_pattern(),
      target: build_molecule_target(48, 0x87654321UL),
      expect_induced_nonzero: true,
      expect_mono_nonzero: true,
    },
    {
      pattern: build_diamond_loop_pattern(),
      target: build_cfg_target(42, 0xCAFEBABEUL),
      expect_induced_nonzero: true,
      expect_mono_nonzero: true,
    },
    {
      pattern: build_sparse_diamond_mono_pattern(),
      target: build_clique_with_chords_target(24, 0xDEADBEEFUL),
      expect_induced_nonzero: false,
      expect_mono_nonzero: true,
    },
    {
      pattern: build_ffl_pattern(),
      target: build_ppi_motif_target(36, 0x9E3779B97F4A7C15UL),
      expect_induced_nonzero: false,
      expect_mono_nonzero: true,
    },
    {
      pattern: build_impossible_pattern(),
      target: build_molecule_target(30, 0xABCDEF01UL),
      expect_induced_nonzero: false,
      expect_mono_nonzero: false,
    },
  ]
}
