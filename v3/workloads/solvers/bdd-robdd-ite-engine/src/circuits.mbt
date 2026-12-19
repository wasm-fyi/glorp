///|
/// Combinational Fault Trees, Adder Equivalence Prover, and N-Queens ROBDD Benchmarks.

///|
/// 1) Industrial Fault Tree Analysis (FTA) with interleaved variable ordering
///    that shrinks significantly under Rudell variable reordering while preserving sat_count.
pub fn run_fault_tree_suite() -> UInt64 {
  // 20 basic failure events across 4 redundant subsystems + k-out-of-n voting + common cause
  // Intentionally interleave subsystem variables (0,4,8,12,16 ...) so sifting improves DAG size!
  let mgr = BddManager::new(20)
  let v = Array::makei(20, fn(i) { mgr.var_bdd(i) })

  let k_of_3 = fn(a : Int, b : Int, c : Int) -> Int {
    // 2-out-of-3 majority failure gate: (a & b) | (a & c) | (b & c)
    let ab = mgr.and2(a, b)
    let ac = mgr.and2(a, c)
    let bc = mgr.and2(b, c)
    mgr.or2(ab, mgr.or2(ac, bc))
  }

  // Subsystem A (events 0, 4, 8, 12, 16)
  let sub_a = mgr.or2(k_of_3(v[0], v[4], v[8]), mgr.and2(v[12], v[16]))
  // Subsystem B (events 1, 5, 9, 13, 17)
  let sub_b = mgr.or2(k_of_3(v[1], v[5], v[9]), mgr.and2(v[13], v[17]))
  // Subsystem C (events 2, 6, 10, 14, 18)
  let sub_c = mgr.and2(mgr.or2(v[2], v[6]), k_of_3(v[10], v[14], v[18]))
  // Subsystem D (events 3, 7, 11, 15, 19)
  let sub_d = mgr.or2(mgr.and2(v[3], v[7]), mgr.and2(v[11], mgr.or2(v[15], v[19])))

  // Top-level system failure: (sub_a & sub_b) | (sub_c & sub_d) | common-cause(v[0] & v[1] & v[15])
  let top_ab = mgr.and2(sub_a, sub_b)
  let top_cd = mgr.and2(sub_c, sub_d)
  let ccf = mgr.and2(v[0], mgr.and2(v[1], v[15]))
  let top_fail = mgr.or2(mgr.or2(top_ab, top_cd), ccf)

  let cnt_before = mgr.sat_count(top_fail)
  let size_before = mgr.dag_size(top_fail)

  // Existentially quantify common-cause event v[15] and verify projection
  let proj_fail = mgr.exists(top_fail, 15)
  let cnt_proj = mgr.sat_count(proj_fail)
  if cnt_proj < cnt_before {
    panic()
  }

  // Run Rudell adjacent-swap sifting and verify exact sat_count invariance!
  let opt_root = mgr.sift_minimize(top_fail)
  let cnt_after = mgr.sat_count(opt_root)
  let size_after = mgr.dag_size(opt_root)
  if cnt_before != cnt_after || size_after > size_before {
    panic()
  }

  let mut h : UInt64 = 0xF7A0_0001_1234_5678UL
  h = (h * 1099511628211UL) ^ (cnt_after % 1_000_000_007N).to_int().to_uint64()
  h = (h * 1099511628211UL) ^ ((cnt_after >> 32) % 1_000_000_007N).to_int().to_uint64()
  h = (h * 1099511628211UL) ^ size_before.to_uint64()
  h = (h * 1099511628211UL) ^ size_after.to_uint64()
  h = (h * 1099511628211UL) ^ mgr.cache_hits.to_uint64()
  h
}

///|
/// 2) Combinational Equivalence Check: 6-bit Ripple-Carry Adder vs Carry-Lookahead Adder.
pub fn run_adder_equivalence() -> UInt64 {
  let bits = 6
  // Interleaved variables a_0, b_0, a_1, b_1, ... keep ROBDD compact
  let mgr = BddManager::new(bits * 2)
  let a = Array::makei(bits, fn(i) { mgr.var_bdd(i * 2) })
  let b = Array::makei(bits, fn(i) { mgr.var_bdd(i * 2 + 1) })

  // Ripple-carry adder
  let rc_sum : Array[Int] = []
  let mut carry = BDD_FALSE
  for i = 0; i < bits; i = i + 1 {
    let axorb = mgr.xor2(a[i], b[i])
    rc_sum.push(mgr.xor2(axorb, carry))
    let gen = mgr.and2(a[i], b[i])
    let prop_c = mgr.and2(axorb, carry)
    carry = mgr.or2(gen, prop_c)
  }
  let rc_cout = carry

  // Carry-lookahead adder
  let g = Array::makei(bits, fn(i) { mgr.and2(a[i], b[i]) })
  let p = Array::makei(bits, fn(i) { mgr.or2(a[i], b[i]) })
  let cla_c : Array[Int] = Array::make(bits + 1, BDD_FALSE)
  for i = 0; i < bits; i = i + 1 {
    // c_{i+1} = g_i | (p_i & g_{i-1}) | ...
    let mut ci = g[i]
    let mut p_chain = p[i]
    let mut j = i - 1
    while j >= 0 {
      ci = mgr.or2(ci, mgr.and2(p_chain, g[j]))
      p_chain = mgr.and2(p_chain, p[j])
      j = j - 1
    }
    cla_c[i + 1] = ci
  }

  let mut total_nodes = 0
  for i = 0; i < bits; i = i + 1 {
    let cla_s = mgr.xor2(mgr.xor2(a[i], b[i]), cla_c[i])
    // Canonical ROBDD equivalence check: identical Boolean functions MUST have identical node IDs!
    if rc_sum[i] != cla_s {
      panic()
    }
    total_nodes = total_nodes + mgr.dag_size(rc_sum[i])
  }
  if rc_cout != cla_c[bits] {
    panic()
  }

  let cout_cnt = mgr.sat_count(rc_cout)
  let mut h : UInt64 = 0xADD6_EC00_0000_0001UL
  h = (h * 1099511628211UL) ^ total_nodes.to_uint64()
  h = (h * 1099511628211UL) ^ cout_cnt.to_int().to_uint64()
  h = (h * 1099511628211UL) ^ mgr.nodes.length().to_uint64()
  h
}

///|
/// 3) N-Queens ROBDD Builder & Linear-Time Solution Counter (N = 4 -> 2, N = 5 -> 10).
pub fn run_nqueens_bdd(n : Int) -> Int {
  let mgr = BddManager::new(n * n)
  let q = fn(r : Int, c : Int) -> Int { mgr.var_bdd(r * n + c) }

  let mut bdd = BDD_TRUE
  // At least one queen per row
  for r = 0; r < n; r = r + 1 {
    let mut row_or = BDD_FALSE
    for c = 0; c < n; c = c + 1 {
      row_or = mgr.or2(row_or, q(r, c))
    }
    bdd = mgr.and2(bdd, row_or)
  }

  // Pairwise non-attacking constraints (row, col, diagonals)
  for r1 = 0; r1 < n; r1 = r1 + 1 {
    for c1 = 0; c1 < n; c1 = c1 + 1 {
      let q1 = q(r1, c1)
      let mut conflicts = BDD_FALSE
      for r2 = r1; r2 < n; r2 = r2 + 1 {
        for c2 = 0; c2 < n; c2 = c2 + 1 {
          if r2 == r1 && c2 <= c1 {
            continue
          }
          let dr = r2 - r1
          let dc = if c2 >= c1 { c2 - c1 } else { c1 - c2 }
          if r1 == r2 || c1 == c2 || dr == dc {
            conflicts = mgr.or2(conflicts, q(r2, c2))
          }
        }
      }
      if conflicts != BDD_FALSE {
        let clause = mgr.implies(q1, mgr.not(conflicts))
        bdd = mgr.and2(bdd, clause)
      }
    }
  }

  mgr.sat_count(bdd).to_int()
}
