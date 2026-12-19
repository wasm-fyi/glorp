// ============================================================================
// Exported Benchmark Entrypoint: Equality-Saturation SQL Optimizer on WasmGC
// ============================================================================

pub fn benchmark() -> UInt64 {
  let catalog = build_catalog()
  let queries = build_query_suite()

  // Two realistic cost profiles: standard OLAP memory budget vs constrained memory budget
  let configs : Array[CostConfig] = [
    {
      hash_mem_rows: 120000.0,
      seq_page_cost: 1.0,
      idx_probe_cost: 3.5,
      cpu_tuple_cost: 0.01,
    },
    {
      hash_mem_rows: 8000.0,
      seq_page_cost: 1.2,
      idx_probe_cost: 2.8,
      cpu_tuple_cost: 0.012,
    },
  ]

  let mut hash = 14695981039346656037UL

  for c = 0; c < configs.length(); c = c + 1 {
    let cfg = configs[c]
    for q = 0; q < queries.length(); q = q + 1 {
      let eg = EGraph::new(catalog)
      let root = eg.add_expr(queries[q])

      // Measure baseline unoptimized cost before equality saturation
      let base_res = extract_best(eg, cfg, root)

      // Run full equality saturation (logical + predicate + physical rewrites)
      let sat = saturate(eg, 6, 1600)

      // Extract minimum-cost physical query plan via PriorityQueue DP
      let opt_res = extract_best(eg, cfg, root)

      // Sanity invariant: saturation must never worsen optimal plan cost
      if opt_res.best_cost > base_res.best_cost + 1.0e-3 {
        return 0xDEAD0000UL | (c * 16 + q).to_uint64()
      }

      // Fold e-graph saturation telemetry & extracted physical plan signature
      hash = fnv_u64(hash, opt_res.plan_hash)
      hash = fnv_u64(hash, opt_res.best_cost.to_uint64())
      hash = fnv_u64(hash, opt_res.plan_nodes.to_uint64())
      hash = fnv_u64(
        hash,
        (opt_res.hash_joins * 17 +
          opt_res.merge_joins * 31 +
          opt_res.inl_joins * 53 +
          opt_res.index_scans * 71 +
          opt_res.seq_scans * 97).to_uint64(),
      )
      hash = fnv_u64(hash, eg.total_nodes.to_uint64())
      hash = fnv_u64(hash, eg.total_unions.to_uint64())
      hash = fnv_u64(hash, eg.live_class_count().to_uint64())
      hash = fnv_u64(hash, sat.iterations.to_uint64())
      hash = fnv_u64(hash, sat.rules_fired.to_uint64())
      hash = fnv_u64(hash, if sat.saturated { 1UL } else { 0UL })
      hash = fnv_u64(hash, eg.rebuild_passes.to_uint64())
    }
  }

  hash
}
