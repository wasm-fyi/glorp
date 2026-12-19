// ============================================================================
// Dynamic Forest Workload Generator & Cross-Verification Driver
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

fn assert_stats_eq(a : CompStats, b : CompStats) -> Unit {
  if a.vcount != b.vcount ||
    a.sum != b.sum ||
    a.min_val != b.min_val ||
    a.max_val != b.max_val {
    abort("ETT stats mismatch against BFS forest oracle")
  }
}

fn mix_stats(h0 : UInt64, st : CompStats) -> UInt64 {
  let mut h = fnv_mix_int(h0, st.vcount)
  h = fnv_mix(h, st.sum.reinterpret_as_uint64())
  h = fnv_mix(h, st.min_val.reinterpret_as_uint64())
  h = fnv_mix(h, st.max_val.reinterpret_as_uint64())
  h
}

/// Runs a dynamic forest simulation with full oracle cross-verification.
fn run_verified_workload(
  n : Int,
  ops : Int,
  seed : UInt64,
  check_oracle : Bool,
) -> UInt64 {
  let rng = Lcg::new(seed)
  let init_vals = Array::makei(n, fn(i) {
    ((i * 17 + 5) % 97).to_int64() - 25L
  })
  let ett = EulerTourTree::new(n, init_vals, seed ^ 0x55aa55aa55aa55aaUL)
  let oracle = ForestOracle::new(n, init_vals)
  let active_edges : Array[(Int, Int)] = []

  let mut h = 14695981039346656037UL

  // Initial spanning forest links (~75% of n)
  for step = 0; step < (n * 3) / 4; step = step + 1 {
    let u = rng.next_int(n)
    let v = rng.next_int(n)
    let ok = ett.link(u, v)
    if check_oracle {
      let ok2 = oracle.link(u, v)
      if ok != ok2 {
        abort("initial link mismatch")
      }
    }
    if ok {
      active_edges.push((u, v))
    }
  }

  for op = 0; op < ops; op = op + 1 {
    let kind = rng.next_int(100)
    if kind < 26 {
      // Link attempt
      let u = rng.next_int(n)
      let v = rng.next_int(n)
      let ok = ett.link(u, v)
      if check_oracle && ok != oracle.link(u, v) {
        abort("link mismatch")
      }
      if ok {
        active_edges.push((u, v))
      }
      h = fnv_mix_int(h, if ok { 1 } else { 0 })
    } else if kind < 46 {
      // Cut existing edge
      if !active_edges.is_empty() {
        let ei = rng.next_int(active_edges.length())
        let (u, v) = active_edges[ei]
        let ok = ett.cut(u, v)
        if !ok {
          abort("expected active edge missing in ETT")
        }
        if check_oracle && !oracle.cut(u, v) {
          abort("cut mismatch")
        }
        let last = active_edges.pop()
        match last {
          Some(le) =>
            if ei < active_edges.length() {
              active_edges[ei] = le
            }
          None => ()
        }
        h = fnv_mix_int(h, u ^ v)
      }
    } else if kind < 56 {
      // Reroot
      let u = rng.next_int(n)
      ett.reroot(u)
    } else if kind < 66 {
      // Point vertex add
      let u = rng.next_int(n)
      let delta = (rng.next_int(41) - 20).to_int64()
      ett.add_vertex(u, delta)
      if check_oracle {
        oracle.add_vertex(u, delta)
      }
    } else if kind < 74 {
      // Lazy component add
      let u = rng.next_int(n)
      let delta = (rng.next_int(25) - 12).to_int64()
      ett.add_component(u, delta)
      if check_oracle {
        oracle.add_component(u, delta)
      }
    } else if kind < 82 {
      // Subtree lazy add via cut + lazy add + link
      if !active_edges.is_empty() {
        let ei = rng.next_int(active_edges.length())
        let (a, b) = active_edges[ei]
        let (u, p) = if (op & 1) == 0 { (a, b) } else { (b, a) }
        let delta = (rng.next_int(19) - 9).to_int64()
        ett.add_subtree(u, p, delta)
        if check_oracle {
          oracle.add_subtree(u, p, delta)
        }
      }
    } else if kind < 91 {
      // Component query
      let u = rng.next_int(n)
      let st = ett.query_component(u)
      if check_oracle {
        assert_stats_eq(st, oracle.query_component(u))
      }
      h = mix_stats(h, st)
    } else {
      // Subtree aggregate query + connectivity check
      if !active_edges.is_empty() {
        let ei = rng.next_int(active_edges.length())
        let (a, b) = active_edges[ei]
        let (u, p) = if (op & 1) == 0 { (a, b) } else { (b, a) }
        let st = ett.query_subtree(u, p)
        if check_oracle {
          assert_stats_eq(st, oracle.query_subtree(u, p))
        }
        h = mix_stats(h, st)
      }
      let x = rng.next_int(n)
      let y = rng.next_int(n)
      let c = ett.connected(x, y)
      if check_oracle && c != oracle.connected(x, y) {
        abort("connected() mismatch")
      }
      h = fnv_mix_int(h, if c { 1 } else { 0 })
    }
  }

  // Final full sweep over all vertices
  for v = 0; v < n; v = v + 1 {
    let st = ett.query_component(v)
    if check_oracle {
      assert_stats_eq(st, oracle.query_component(v))
    }
    h = mix_stats(h, st)
  }
  h = fnv_mix_int(h, ett.link_count)
  h = fnv_mix_int(h, ett.cut_count)
  h
}
