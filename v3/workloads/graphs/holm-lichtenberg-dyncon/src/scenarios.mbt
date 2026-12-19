// Dynamic Graph Benchmark Scenarios for Holm-de Lichtenberg-Thorup Connectivity
//
// Scenario 1: Oracle-verified adversarial random + bridge-cascade workload (N=96)
// Scenario 2: Multi-cluster community network with redundant bridge waves (N=384)
// Scenario 3: 2D Grid Percolation with fault-line severing & chord healing (N=484)

fn run_adversarial_verified_scenario() -> UInt64 {
  let n = 96
  let rng = Rng::new(0x123456789abcdef0UL)
  let hdt = HdtDynCon::new(n, 0xfeedfacecafebeefUL)
  let refg = RefGraph::new(n)
  let active_u : Array[Int] = Array::new(capacity=512)
  let active_v : Array[Int] = Array::new(capacity=512)
  let mut h : UInt64 = 0xcbf29ce484222325UL

  // 1200 mixed inserts, deletes, and queries with periodic exact BFS oracle checks
  for step = 0; step < 1200; step = step + 1 {
    let mode = step % 300
    // Oscillate between dense-growth phase and aggressive-deletion phase
    let want_insert = if mode < 160 {
      active_u.length() < 260 && rng.next_int(100) < 68
    } else {
      active_u.length() < 40 || rng.next_int(100) < 30
    }

    if want_insert {
      let u = rng.next_int(n)
      let mut v = rng.next_int(n)
      // Bias 50% toward local cluster edges to create deep level promotions
      if rng.next_int(2) == 0 {
        let cluster = (u / 16) * 16
        v = cluster + rng.next_int(16)
      }
      if u != v && !hdt.has_edge(u, v) {
        let ok = hdt.insert_edge(u, v)
        if ok {
          refg.insert_edge(u, v)
          active_u.push(u)
          active_v.push(v)
        }
      }
    } else if active_u.length() > 0 {
      let idx = rng.next_int(active_u.length())
      let last = active_u.length() - 1
      let u = active_u[idx]
      let v = active_v[idx]
      active_u[idx] = active_u[last]
      active_v[idx] = active_v[last]
      let _ = active_u.pop()
      let _ = active_v.pop()
      let ok = hdt.delete_edge(u, v)
      if !ok {
        abort("expected edge to exist in HDT")
      }
      refg.delete_edge(u, v)
    }

    // Interleaved connectivity query
    let qu = rng.next_int(n)
    let qv = rng.next_int(n)
    let conn = hdt.connected(qu, qv)
    h = mix64(h, if conn { 0x11UL } else { 0x22UL })
    h = mix64(h, hdt.components.to_uint64())

    if step % 150 == 149 {
      h = mix64(h, refg.verify_against(hdt, rng))
    }
  }

  h = mix64(h, hdt.stats.tree_promotions.to_uint64())
  h = mix64(h, hdt.stats.nontree_promotions.to_uint64())
  h = mix64(h, hdt.stats.replacements_found.to_uint64())
  h = mix64(h, hdt.stats.max_level_reached.to_uint64())
  h
}

fn run_community_bridge_cascade() -> UInt64 {
  // 12 dense communities of 32 nodes each = 384 vertices, linked by redundant
  // multi-hop bridge rings. Repeatedly severing spanning-tree bridges triggers
  // deep multi-level tree & non-tree edge promotions across F_0..F_7.
  let clusters = 12
  let csize = 32
  let n = clusters * csize
  let rng = Rng::new(0x3141592653589793UL)
  let hdt = HdtDynCon::new(n, 0x2718281828459045UL)
  let mut h : UInt64 = 0x84222325cbf29ce4UL

  let bridge_u : Array[Int] = Array::new(capacity=256)
  let bridge_v : Array[Int] = Array::new(capacity=256)

  // Build dense communities (each cluster has a ring + 3 random chords per node)
  for c = 0; c < clusters; c = c + 1 {
    let base = c * csize
    for i = 0; i < csize; i = i + 1 {
      let _ = hdt.insert_edge(base + i, base + (i + 1) % csize)
      let _ = hdt.insert_edge(base + i, base + (i + 5) % csize)
      let _ = hdt.insert_edge(base + i, base + (i + 13) % csize)
    }
  }

  // Run 6 waves of bridge construction, stress querying, and bridge severing
  for wave = 0; wave < 6; wave = wave + 1 {
    bridge_u.clear()
    bridge_v.clear()

    // Connect communities in a ring + chordal shortcuts with 3 parallel bridges each
    for c = 0; c < clusters; c = c + 1 {
      let c_next = (c + 1) % clusters
      let c_jump = (c + 3 + (wave % 3)) % clusters
      for b = 0; b < 3; b = b + 1 {
        let u1 = c * csize + rng.next_int(csize)
        let v1 = c_next * csize + rng.next_int(csize)
        if hdt.insert_edge(u1, v1) {
          bridge_u.push(u1)
          bridge_v.push(v1)
        }
        let u2 = c * csize + rng.next_int(csize)
        let v2 = c_jump * csize + rng.next_int(csize)
        if hdt.insert_edge(u2, v2) {
          bridge_u.push(u2)
          bridge_v.push(v2)
        }
      }
    }

    // Intra-cluster churn: cut and rewire 64 intra-cluster edges
    for _k = 0; _k < 64; _k = _k + 1 {
      let c = rng.next_int(clusters)
      let base = c * csize
      let i = rng.next_int(csize)
      let _ = hdt.delete_edge(base + i, base + (i + 5) % csize)
      let _ = hdt.insert_edge(base + i, base + (i + 7 + wave) % csize)
    }

    // Shuffle and sever all inter-cluster bridges one by one, querying connectivity!
    let m = bridge_u.length()
    for i = m - 1; i > 0; i = i - 1 {
      let j = rng.next_int(i + 1)
      let tu = bridge_u[i]
      let tv = bridge_v[i]
      bridge_u[i] = bridge_u[j]
      bridge_v[i] = bridge_v[j]
      bridge_u[j] = tu
      bridge_v[j] = tv
    }

    for i = 0; i < m; i = i + 1 {
      let u = bridge_u[i]
      let v = bridge_v[i]
      let _ = hdt.delete_edge(u, v)
      let still_conn = hdt.connected(u, v)
      let sz_u = hdt.component_size(u)
      h = mix64(h, if still_conn { 1UL } else { 0UL })
      h = mix64(h, sz_u.to_uint64())
      h = mix64(h, hdt.components.to_uint64())
    }
  }

  h = mix64(h, hdt.stats.tree_promotions.to_uint64())
  h = mix64(h, hdt.stats.nontree_promotions.to_uint64())
  h = mix64(h, hdt.stats.replacements_found.to_uint64())
  h = mix64(h, hdt.stats.max_level_reached.to_uint64())
  h
}

fn run_grid_percolation_faults() -> UInt64 {
  // 22 x 22 = 484-vertex 2D grid with diagonal chords, subjected to vertical
  // and horizontal fault-line cuts that bisect giant components in half and
  // heal perpendicular fractures.
  let side = 22
  let n = side * side
  let rng = Rng::new(0xdeadbeef01234567UL)
  let hdt = HdtDynCon::new(n, 0x9988776655443322UL)
  let mut h : UInt64 = 0x100000001b3UL

  // Build full 2D grid
  for y = 0; y < side; y = y + 1 {
    for x = 0; x < side; x = x + 1 {
      let id = y * side + x
      if x + 1 < side {
        let _ = hdt.insert_edge(id, id + 1)
      }
      if y + 1 < side {
        let _ = hdt.insert_edge(id, id + side)
      }
    }
  }

  // Verify single connected giant component of size 484
  if hdt.components != 1 || hdt.component_size(0) != n {
    abort("grid initialization failed")
  }

  // Perform 5 fracture-and-heal cycles along bisecting fault lines
  for cycle = 0; cycle < 5; cycle = cycle + 1 {
    let split_col = 4 + ((cycle * 3) % (side - 8))
    let split_row = 4 + ((cycle * 5 + 2) % (side - 8))

    // Sever vertical fault line across the grid
    for y = 0; y < side; y = y + 1 {
      let left_v = y * side + split_col
      let right_v = left_v + 1
      let _ = hdt.delete_edge(left_v, right_v)
      h = mix64(h, hdt.components.to_uint64())
      if y == side - 1 {
        if hdt.connected(0, side - 1) {
          abort("vertical fault should have disconnected corners")
        }
      }
    }

    // Sever horizontal fault line -> splits into 4 quadrants
    for x = 0; x < side; x = x + 1 {
      let top_v = split_row * side + x
      let bot_v = top_v + side
      let _ = hdt.delete_edge(top_v, bot_v)
    }

    // Query quadrant sizes and cross-quadrant connectivity
    let q0 = hdt.component_size(0)
    let q1 = hdt.component_size(side - 1)
    let q2 = hdt.component_size((side - 1) * side)
    let q3 = hdt.component_size(n - 1)
    if q0 + q1 + q2 + q3 != n || hdt.components != 4 {
      abort("4-quadrant split invariant failed")
    }
    h = mix64(h, q0.to_uint64())
    h = mix64(h, q1.to_uint64())
    h = mix64(h, q2.to_uint64())
    h = mix64(h, q3.to_uint64())

    // Add 32 random cross-fault shortcut chords, then delete them
    let chords_u : Array[Int] = Array::new(capacity=32)
    let chords_v : Array[Int] = Array::new(capacity=32)
    for _k = 0; _k < 32; _k = _k + 1 {
      let u = rng.next_int(n)
      let v = rng.next_int(n)
      if hdt.insert_edge(u, v) {
        chords_u.push(u)
        chords_v.push(v)
      }
    }
    h = mix64(h, hdt.components.to_uint64())
    for k = 0; k < chords_u.length(); k = k + 1 {
      let _ = hdt.delete_edge(chords_u[k], chords_v[k])
    }

    // Heal vertical and horizontal fault lines back to 1 component
    for y = 0; y < side; y = y + 1 {
      let left_v = y * side + split_col
      let _ = hdt.insert_edge(left_v, left_v + 1)
    }
    for x = 0; x < side; x = x + 1 {
      let top_v = split_row * side + x
      let _ = hdt.insert_edge(top_v, top_v + side)
    }
    if hdt.components != 1 {
      abort("grid heal invariant failed")
    }
  }

  h = mix64(h, hdt.stats.tree_promotions.to_uint64())
  h = mix64(h, hdt.stats.nontree_promotions.to_uint64())
  h = mix64(h, hdt.stats.replacements_found.to_uint64())
  h = mix64(h, hdt.stats.max_level_reached.to_uint64())
  h
}
