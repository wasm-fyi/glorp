// ============================================================================
// Benchmark Entrypoint: Semi-Naive Bottom-Up Stratified Datalog Solver
// ============================================================================

fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 31)
}

fn hash_relation_order_independent(rel : Relation) -> UInt64 {
  // Order-independent XOR/sum hash over all tuples in relation
  let mut acc = 0UL
  for i = 0; i < rel.total.rows.length(); i = i + 1 {
    let row = rel.total.rows[i]
    let mut th = 14695981039346656037UL
    for c = 0; c < row.length(); c = c + 1 {
      th = mix64(th, row[c].to_uint64() + 17UL)
    }
    acc = acc + th
  }
  acc
}

pub fn benchmark() -> UInt64 {
  let mut h : UInt64 = 14695981039346656037UL

  let programs = [
    build_pointsto_program(),
    build_graph_stratified_program(),
    build_cfl_reach_program(),
  ]

  for pi = 0; pi < programs.length(); pi = pi + 1 {
    let prog = programs[pi]
    try {
      let (rels, stats) = evaluate_program(prog)
      h = mix64(h, pi.to_uint64())
      h = mix64(h, prog.max_stratum.to_uint64())
      h = mix64(h, prog.scc_count.to_uint64())
      h = mix64(h, stats.rounds.to_uint64())
      h = mix64(h, stats.rules_fired.to_uint64())
      h = mix64(h, stats.total_tuples.to_uint64())
      h = mix64(h, stats.join_cost_sum.to_uint64())

      for ri = 0; ri < rels.length(); ri = ri + 1 {
        h = mix64(h, rels[ri].total.len().to_uint64())
        h = mix64(h, hash_relation_order_independent(rels[ri]))
      }
    } catch {
      _ => abort("stratified Datalog evaluation failed")
    }
  }

  // Verify unstratifiable negative cycle is rejected via DatalogError
  let bad = build_unstratifiable_program()
  let rejected = try {
    let _ = evaluate_program(bad)
    0UL
  } catch {
    UnstratifiableNegation(pid) => 0x9000UL + pid.to_uint64()
    ArityMismatch(pid) => 0xA000UL + pid.to_uint64()
  }
  if rejected == 0UL {
    abort("unstratifiable program was not rejected")
  }
  h = mix64(h, rejected)
  h
}
