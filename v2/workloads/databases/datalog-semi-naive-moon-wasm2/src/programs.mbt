// ============================================================================
// Stratified Datalog Benchmark Programs:
//   1. Stratified Graph Reachability, Trusted Paths & Mutual SCCs (+ BFS oracle)
//   2. Andersen Points-To & Taint Vulnerability Analysis
//   3. Context-Free Same-Generation (Dyck) 3-Way Join Fixpoint
// ============================================================================

fn t_arr2(a : Int, b : Int) -> FixedArray[Int] {
  let out = FixedArray::make(2, 0)
  out[0] = a
  out[1] = b
  out
}

fn t_arr1(a : Int) -> FixedArray[Int] {
  let out = FixedArray::make(1, 0)
  out[0] = a
  out
}

fn hash_relation(rel : Relation) -> UInt64 {
  let mut h = 14695981039346656037UL
  let rows = rel.full.rows
  // Order-independent XOR sum + sorted aggregate so hash is canonical
  let mut xor_sum = 0UL
  let mut add_sum = 0UL
  for i = 0; i < rows.length(); i = i + 1 {
    let th = hash_tuple(rows[i])
    xor_sum = xor_sum ^ th
    add_sum = add_sum + th
  }
  h = fnv_mix(h, rel.id.to_uint64())
  h = fnv_mix(h, rel.arity.to_uint64())
  h = fnv_mix(h, rel.name.length().to_uint64())
  h = fnv_mix(h, rows.length().to_uint64())
  h = fnv_mix(h, xor_sum)
  h = fnv_mix(h, add_sum)
  h
}

fn run_graph_stratified_program() -> UInt64 {
  let prog = DatalogProgram::new()
  let r_node = prog.decl_rel("node", 1)
  let r_edge = prog.decl_rel("edge", 2)
  let r_blocked = prog.decl_rel("blocked", 2)
  let r_compromised = prog.decl_rel("compromised", 1)
  let r_trusted_edge = prog.decl_rel("trusted_edge", 2)
  let r_reach = prog.decl_rel("reach", 2)
  let r_trusted_reach = prog.decl_rel("trusted_reach", 2)
  let r_unreachable = prog.decl_rel("unreachable", 1)
  let r_mutual_scc = prog.decl_rel("mutual_scc", 2)

  let n_nodes = 80
  let adj : Array[Array[Int]] = Array::make(n_nodes, [])
  for i = 0; i < n_nodes; i = i + 1 {
    adj[i] = []
    prog.relations[r_node].add_fact(t_arr1(i))
    if (i % 13) == 5 {
      prog.relations[r_compromised].add_fact(t_arr1(i))
    }
  }

  // Build deterministic directed graph with cycles and isolated islands (nodes 72..79 disconnected from 0)
  for u = 0; u < 72; u = u + 1 {
    let v1 = (u + 1) % 72
    let v2 = (u * 5 + 3) % 72
    prog.relations[r_edge].add_fact(t_arr2(u, v1))
    adj[u].push(v1)
    if v2 != v1 {
      prog.relations[r_edge].add_fact(t_arr2(u, v2))
      adj[u].push(v2)
    }
    if (u % 11) == 0 {
      prog.relations[r_blocked].add_fact(t_arr2(u, v2))
    }
  }
  for u = 72; u < 79; u = u + 1 {
    prog.relations[r_edge].add_fact(t_arr2(u, u + 1))
    adj[u].push(u + 1)
  }

  let x = Var(0)
  let y = Var(1)
  let z = Var(2)

  // reach(X, Y) :- edge(X, Y).
  prog.add_rule({ pred: r_reach, terms: [x, y] }, [Pos({ pred: r_edge, terms: [x, y] })])
  // reach(X, Z) :- reach(X, Y), edge(Y, Z).
  prog.add_rule(
    { pred: r_reach, terms: [x, z] },
    [Pos({ pred: r_reach, terms: [x, y] }), Pos({ pred: r_edge, terms: [y, z] })],
  )

  // trusted_edge(X, Y) :- edge(X, Y), not blocked(X, Y), not compromised(Y).
  prog.add_rule(
    { pred: r_trusted_edge, terms: [x, y] },
    [
      Pos({ pred: r_edge, terms: [x, y] }),
      Neg({ pred: r_blocked, terms: [x, y] }),
      Neg({ pred: r_compromised, terms: [y] }),
    ],
  )

  // trusted_reach(X, Y) :- trusted_edge(X, Y).
  prog.add_rule({ pred: r_trusted_reach, terms: [x, y] }, [Pos({ pred: r_trusted_edge, terms: [x, y] })])
  // trusted_reach(X, Z) :- trusted_reach(X, Y), trusted_edge(Y, Z).
  prog.add_rule(
    { pred: r_trusted_reach, terms: [x, z] },
    [Pos({ pred: r_trusted_reach, terms: [x, y] }), Pos({ pred: r_trusted_edge, terms: [y, z] })],
  )

  // unreachable(X) :- node(X), not reach(0, X), X <> 0.
  prog.add_rule(
    { pred: r_unreachable, terms: [x] },
    [Pos({ pred: r_node, terms: [x] }), Neg({ pred: r_reach, terms: [Const(0), x] }), Neq(x, Const(0))],
  )

  // mutual_scc(X, Y) :- trusted_reach(X, Y), trusted_reach(Y, X), X < Y.
  prog.add_rule(
    { pred: r_mutual_scc, terms: [x, y] },
    [
      Pos({ pred: r_trusted_reach, terms: [x, y] }),
      Pos({ pred: r_trusted_reach, terms: [y, x] }),
      Lt(x, y),
    ],
  )

  let (ok, stats) = evaluate_datalog(prog)
  if !ok || stats.fixpoint_iters == 0 {
    return 0xDEAD0001UL
  }

  // Cross-check reach(0, *) and unreachable(*) against independent BFS oracle!
  let vis = Array::make(n_nodes, false)
  let q : Array[Int] = []
  for i = 0; i < adj[0].length(); i = i + 1 {
    let nb = adj[0][i]
    if !vis[nb] {
      vis[nb] = true
      q.push(nb)
    }
  }
  let mut head = 0
  while head < q.length() {
    let u = q[head]
    head = head + 1
    for i = 0; i < adj[u].length(); i = i + 1 {
      let nb = adj[u][i]
      if !vis[nb] {
        vis[nb] = true
        q.push(nb)
      }
    }
  }
  for v = 1; v < n_nodes; v = v + 1 {
    let in_reach = prog.relations[r_reach].full.contains(t_arr2(0, v))
    let in_unreach = prog.relations[r_unreachable].full.contains(t_arr1(v))
    if in_reach != vis[v] || in_unreach == vis[v] {
      return 0xDEAD0002UL | v.to_uint64()
    }
  }

  let mut h = 14695981039346656037UL
  h = fnv_mix(h, hash_relation(prog.relations[r_reach]))
  h = fnv_mix(h, hash_relation(prog.relations[r_trusted_reach]))
  h = fnv_mix(h, hash_relation(prog.relations[r_unreachable]))
  h = fnv_mix(h, hash_relation(prog.relations[r_mutual_scc]))
  h = fnv_mix(h, stats.strata_count.to_uint64())
  h = fnv_mix(h, stats.fixpoint_iters.to_uint64())
  h = fnv_mix(h, stats.trie_probes.to_uint64())
  h
}

fn run_points_to_program() -> UInt64 {
  let prog = DatalogProgram::new()
  let r_addr = prog.decl_rel("addr", 2)
  let r_assign = prog.decl_rel("assign", 2)
  let r_load = prog.decl_rel("load", 2)
  let r_store = prog.decl_rel("store", 2)
  let r_source = prog.decl_rel("source", 1)
  let r_sink = prog.decl_rel("sink", 1)
  let r_sanitized = prog.decl_rel("sanitized", 1)
  let r_pts = prog.decl_rel("pts", 2)
  let r_tainted = prog.decl_rel("tainted", 1)
  let r_vuln = prog.decl_rel("vuln", 1)

  // Variables 0..63, Heap Objects 100..131
  for i = 0; i < 32; i = i + 1 {
    prog.relations[r_addr].add_fact(t_arr2(i, 100 + (i % 24)))
    if (i % 4) == 0 {
      prog.relations[r_source].add_fact(t_arr1(100 + (i % 24)))
    }
  }
  for i = 0; i < 56; i = i + 1 {
    prog.relations[r_assign].add_fact(t_arr2((i + 7) % 64, i))
    if (i % 5) == 0 {
      prog.relations[r_load].add_fact(t_arr2((i + 19) % 64, i))
    }
    if (i % 7) == 0 {
      prog.relations[r_store].add_fact(t_arr2(i, (i + 3) % 64))
    }
    if i >= 48 {
      prog.relations[r_sink].add_fact(t_arr1(i))
    }
    if (i % 6) == 0 {
      prog.relations[r_sanitized].add_fact(t_arr1(i))
    }
  }

  let p = Var(0)
  let q = Var(1)
  let o = Var(2)
  let r = Var(3)

  prog.add_rule({ pred: r_pts, terms: [p, o] }, [Pos({ pred: r_addr, terms: [p, o] })])
  prog.add_rule(
    { pred: r_pts, terms: [p, o] },
    [Pos({ pred: r_assign, terms: [p, q] }), Pos({ pred: r_pts, terms: [q, o] })],
  )
  prog.add_rule(
    { pred: r_pts, terms: [p, o] },
    [
      Pos({ pred: r_load, terms: [p, q] }),
      Pos({ pred: r_pts, terms: [q, r] }),
      Pos({ pred: r_pts, terms: [r, o] }),
    ],
  )
  prog.add_rule(
    { pred: r_pts, terms: [r, o] },
    [
      Pos({ pred: r_store, terms: [p, q] }),
      Pos({ pred: r_pts, terms: [p, r] }),
      Pos({ pred: r_pts, terms: [q, o] }),
    ],
  )
  prog.add_rule(
    { pred: r_tainted, terms: [p] },
    [Pos({ pred: r_pts, terms: [p, o] }), Pos({ pred: r_source, terms: [o] })],
  )
  prog.add_rule(
    { pred: r_vuln, terms: [p] },
    [
      Pos({ pred: r_sink, terms: [p] }),
      Pos({ pred: r_tainted, terms: [p] }),
      Neg({ pred: r_sanitized, terms: [p] }),
    ],
  )

  let (ok, stats) = evaluate_datalog(prog)
  if !ok || prog.relations[r_pts].full.rows.length() == 0 {
    return 0xDEAD0003UL
  }
  let mut h = hash_relation(prog.relations[r_pts])
  h = fnv_mix(h, hash_relation(prog.relations[r_tainted]))
  h = fnv_mix(h, hash_relation(prog.relations[r_vuln]))
  h = fnv_mix(h, stats.derived_tuples.to_uint64())
  h
}

fn run_same_generation_program() -> UInt64 {
  let prog = DatalogProgram::new()
  let r_up = prog.decl_rel("up", 2)
  let r_flat = prog.decl_rel("flat", 2)
  let r_down = prog.decl_rel("down", 2)
  let r_sg = prog.decl_rel("sg", 2)

  // Layered DAG of depth 6 with cross-links
  for lvl = 0; lvl < 5; lvl = lvl + 1 {
    for j = 0; j < 8; j = j + 1 {
      let child = (lvl + 1) * 8 + j
      let parent1 = lvl * 8 + (j % 8)
      let parent2 = lvl * 8 + ((j + 3) % 8)
      prog.relations[r_up].add_fact(t_arr2(child, parent1))
      prog.relations[r_down].add_fact(t_arr2(parent2, child))
    }
  }
  for j = 0; j < 8; j = j + 1 {
    prog.relations[r_flat].add_fact(t_arr2(j, (j + 1) % 8))
  }

  let x = Var(0)
  let y = Var(1)
  let a = Var(2)
  let b = Var(3)

  prog.add_rule({ pred: r_sg, terms: [x, y] }, [Pos({ pred: r_flat, terms: [x, y] })])
  prog.add_rule(
    { pred: r_sg, terms: [x, y] },
    [
      Pos({ pred: r_up, terms: [x, a] }),
      Pos({ pred: r_sg, terms: [a, b] }),
      Pos({ pred: r_down, terms: [b, y] }),
    ],
  )

  let (ok, stats) = evaluate_datalog(prog)
  if !ok || prog.relations[r_sg].full.rows.length() == 0 {
    return 0xDEAD0004UL
  }
  let mut h = hash_relation(prog.relations[r_sg])
  h = fnv_mix(h, stats.strata_count.to_uint64())
  h = fnv_mix(h, stats.fixpoint_iters.to_uint64())
  h = fnv_mix(h, stats.rule_evals.to_uint64())
  h
}

fn run_datalog_workload() -> UInt64 {
  let h1 = run_graph_stratified_program()
  let h2 = run_points_to_program()
  let h3 = run_same_generation_program()
  let mut out = 14695981039346656037UL
  out = fnv_mix(out, h1)
  out = fnv_mix(out, h2)
  out = fnv_mix(out, h3)
  out
}
