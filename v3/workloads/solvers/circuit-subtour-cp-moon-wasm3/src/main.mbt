fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  let instances : Array[CircuitInstance] = [
    build_clustered_circuit(1, 14, 5, 0xC1BC_0001UL),
    build_clustered_circuit(2, 16, 5, 0xC1BC_0002UL),
    build_clustered_circuit(3, 18, 4, 0xC1BC_0003UL),
    build_grid_circuit(4, 4, 4, 0x6B1D_0004UL),
    build_grid_circuit(5, 4, 5, 0x6B1D_0005UL),
  ]

  for idx = 0; idx < instances.length(); idx = idx + 1 {
    let inst = instances[idx]
    let out = solve_circuit(inst)
    if !out.ok || !verify_hamiltonian_tour(inst, out.tour, out.best_cost) {
      return 0xDEAD_0000_0000_0000UL | inst.id.to_uint64()
    }
    h = fnv1a_u64(h, inst.id.to_uint64())
    h = fnv1a_u64(h, out.best_cost.to_uint64())
    h = fnv1a_u64(h, out.stats.subtour_prunes.to_uint64())
    h = fnv1a_u64(h, out.stats.singleton_prunes.to_uint64())
    h = fnv1a_u64(h, out.stats.indegree_forces.to_uint64())
    h = fnv1a_u64(h, out.stats.scc_checks.to_uint64())
    h = fnv1a_u64(h, out.stats.scc_fails.to_uint64())
    h = fnv1a_u64(h, out.stats.lb_prunes.to_uint64())
    h = fnv1a_u64(h, out.stats.nodes.to_uint64())
    for u = 0; u < out.tour.length(); u = u + 1 {
      h = fnv1a_u64(h, out.tour[u].to_uint64())
    }
  }
  h
}
