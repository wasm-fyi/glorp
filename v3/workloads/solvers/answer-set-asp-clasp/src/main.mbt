///|
/// Answer Set Programming (clasp-style CDCL + Tarjan UFS Loop-Nogood Solver) Benchmark.

fn hash_result(acc : UInt64, tag : UInt64, res : SolveResult) -> UInt64 {
  let mut h = (acc * 1099511628211UL) ^ tag
  h = (h * 1099511628211UL) ^ res.digest
  h = (h * 1099511628211UL) ^ res.models_found.to_uint64()
  h = (h * 1099511628211UL) ^ (if res.unsat { 1UL } else { 0UL })
  h = (h * 1099511628211UL) ^ res.conflicts.to_uint64()
  h = (h * 1099511628211UL) ^ res.ufs_loops.to_uint64()
  h
}

pub fn benchmark() -> UInt64 {
  let mut acc : UInt64 = 0xA59C1A59_0000_0001UL

  // 1. 6-node directed graph with Hamiltonian cycles + disconnected 3-cycles
  let ham6_edges : Array[(Int, Int)] = [
    (0, 1), (1, 2), (2, 0),
    (3, 4), (4, 5), (5, 3),
    (2, 3), (5, 0),
    (0, 3), (3, 1), (1, 4), (4, 2), (2, 5), (5, 1),
  ]
  let r1 = solve_asp(gen_hamiltonian_instance(6, ham6_edges), 16)
  if r1.models_found == 0 || r1.unsat {
    panic()
  }
  acc = hash_result(acc, 1UL, r1)

  // 2. Disconnected 6-node graph with two 3-cycles (must be UNSAT for Hamiltonian cycle!)
  let ham6_unsat : Array[(Int, Int)] = [
    (0, 1), (1, 2), (2, 0), (1, 0), (2, 1), (0, 2),
    (3, 4), (4, 5), (5, 3), (4, 3), (5, 4), (3, 5),
  ]
  let r2 = solve_asp(gen_hamiltonian_instance(6, ham6_unsat), 8)
  if !r2.unsat {
    panic()
  }
  acc = hash_result(acc, 2UL, r2)

  // 3. 7-node directed Hamiltonian cycle instance
  let ham7_edges : Array[(Int, Int)] = [
    (0, 1), (1, 2), (2, 3), (3, 4), (4, 5), (5, 6), (6, 0),
    (0, 2), (2, 4), (4, 6), (6, 1), (1, 3), (3, 5), (5, 0),
    (1, 0), (3, 2), (5, 4),
  ]
  let r3 = solve_asp(gen_hamiltonian_instance(7, ham7_edges), 12)
  if r3.models_found == 0 {
    panic()
  }
  acc = hash_result(acc, 3UL, r3)

  // 4. 3-Coloring + Non-Tight Monotone Reachability on 8-vertex graph
  let col8_edges : Array[(Int, Int)] = [
    (0, 1), (1, 2), (2, 3), (3, 0),
    (4, 5), (5, 6), (6, 7), (7, 4),
    (0, 4), (1, 5), (2, 6), (3, 7),
    (0, 6), (2, 4),
  ]
  let r4 = solve_asp(gen_3col_reach_instance(8, col8_edges), 16)
  if r4.models_found == 0 {
    panic()
  }
  acc = hash_result(acc, 4UL, r4)

  // 5. Non-tight self-supporting cycle probe (SAT without odd loop, UNSAT with odd loop)
  let r5 = solve_asp(gen_non_tight_loop_suite(false), 10)
  if r5.models_found == 0 {
    panic()
  }
  acc = hash_result(acc, 5UL, r5)

  let r6 = solve_asp(gen_non_tight_loop_suite(true), 10)
  if !r6.unsat {
    panic()
  }
  acc = hash_result(acc, 6UL, r6)

  acc
}
