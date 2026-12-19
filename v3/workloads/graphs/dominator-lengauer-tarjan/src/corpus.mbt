// ============================================================================
// Control-Flow Graph Corpus: Structured, Irreducible, Switch/EH & Large SSA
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

/// Nested irreducible multi-entry loop CFG (classic torture test for dominators).
fn build_irreducible_mesh(layers : Int, width : Int, seed : UInt64) -> Cfg {
  let n = 1 + layers * width + 1
  let b = CfgBuilder::new(n, 0, true)
  let rng = Lcg::new(seed)
  let exit_node = n - 1

  for w = 0; w < width; w = w + 1 {
    b.add_edge(0, 1 + w)
  }
  for l = 0; l + 1 < layers; l = l + 1 {
    for w = 0; w < width; w = w + 1 {
      let u = 1 + l * width + w
      let next_base = 1 + (l + 1) * width
      b.add_edge(u, next_base + w)
      b.add_edge(u, next_base + (w + 1) % width)
      // Cross-edges and multi-entry back-edges creating irreducible cycles
      if (w + l) % 2 == 0 {
        let target_l = if l > 0 { l - 1 } else { 0 }
        let target_w = rng.next_int(width)
        b.add_edge(u, 1 + target_l * width + target_w)
      }
      if l + 2 < layers && rng.next_int(3) == 0 {
        b.add_edge(u, 1 + (l + 2) * width + rng.next_int(width))
      }
    }
  }
  for w = 0; w < width; w = w + 1 {
    b.add_edge(1 + (layers - 1) * width + w, exit_node)
  }
  b.build()
}

/// Structured compiler CFG with nested if-else diamonds, while-loops, early returns & switches.
fn build_structured_compiler_cfg(funcs : Int, seed : UInt64) -> Cfg {
  // Each gadget has 11 blocks connected sequentially with loop-backs and switch exits
  let n = 2 + funcs * 11
  let b = CfgBuilder::new(n, 0, funcs <= 25)
  let rng = Lcg::new(seed)
  let global_exit = n - 1

  b.add_edge(0, 1)
  for f = 0; f < funcs; f = f + 1 {
    let base = 1 + f * 11
    let next_entry = if f + 1 < funcs { 1 + (f + 1) * 11 } else { global_exit }
    // Loop header -> switch/if-else arms -> merge -> loop back or exit
    b.add_edge(base + 0, base + 1) // header -> cond1
    b.add_edge(base + 0, base + 8) // header -> loop_exit
    b.add_edge(base + 1, base + 2) // arm A
    b.add_edge(base + 1, base + 3) // arm B
    b.add_edge(base + 1, base + 4) // arm C (switch)
    b.add_edge(base + 2, base + 5)
    b.add_edge(base + 3, base + 5)
    b.add_edge(base + 4, base + 6)
    b.add_edge(base + 5, base + 6) // join1
    b.add_edge(base + 6, base + 7) // inner check
    b.add_edge(base + 7, base + 0) // back-edge to header
    b.add_edge(base + 7, base + 8) // break out
    b.add_edge(base + 7, base + 9) // exception / early return block
    b.add_edge(base + 8, base + 10)
    b.add_edge(base + 9, global_exit)
    b.add_edge(base + 10, next_entry)

    // Occasional cross-gadget jump creating irreducible region
    if f > 2 && rng.next_int(4) == 0 {
      let prev_base = 1 + (f - 1) * 11
      b.add_edge(base + 3, prev_base + 5)
    }
  }
  b.build()
}

/// Deep worst-case chain + back-chords stressing DSU path compression.
fn build_deep_dominance_ladder(n : Int, seed : UInt64) -> Cfg {
  let b = CfgBuilder::new(n, 0, n <= 240)
  let rng = Lcg::new(seed)
  for i = 0; i + 1 < n; i = i + 1 {
    b.add_edge(i, i + 1)
    if i + 3 < n && (i % 3 == 0) {
      b.add_edge(i, i + 3)
    }
    if i > 5 && (i % 5 == 0) {
      let back = rng.next_int(i)
      b.add_edge(i, back)
    }
  }
  // Include a couple of unreachable dead blocks to test unreachable pruning
  if n > 20 {
    b.add_edge(n - 1, n - 1)
  }
  b.build()
}

fn build_cfg_corpus() -> Array[Cfg] {
  [
    build_irreducible_mesh(14, 6, 0x123456789abcdef0UL),
    build_irreducible_mesh(22, 8, 0x0fedcba987654321UL),
    build_structured_compiler_cfg(20, 0xaabbccddeeff0011UL),
    build_structured_compiler_cfg(65, 0x1122334455667788UL),
    build_deep_dominance_ladder(220, 0x9988776655443322UL),
    build_deep_dominance_ladder(520, 0xdeadbeefcafebabeUL),
  ]
}
