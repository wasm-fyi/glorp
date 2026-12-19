// ============================================================================
// Benchmark Entrypoint: Treap-Backed Euler Tour Tree (ETT)
// ============================================================================

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  // 1. Cross-verified dynamic forest runs against naive BFS forest oracle
  h = fnv_mix(h, run_verified_workload(140, 2000, 0x1122334455667788UL, true))
  h = fnv_mix(h, run_verified_workload(220, 2200, 0xabcdef0123456789UL, true))

  // 2. Large-scale ETT dynamic forest workload (O(log N) per operation)
  h = fnv_mix(h, run_verified_workload(750, 7500, 0xdeadbeefcafebabeUL, false))

  h
}
