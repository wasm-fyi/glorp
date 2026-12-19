pub fn benchmark() -> UInt64 {
  let queries = [
    build_snowflake_query(45000.0),
    build_snowflake_query(2500.0), // tight memory budget triggering GraceHashJoin spills
    build_chain_shortcut_query(0xCAFEBABE12345678UL, 30000.0),
    build_dense_cluster_query(22000.0),
    build_hybrid_bi_query(18000.0),
  ]

  let mut hash = 14695981039346656037UL
  for q = 0; q < queries.length(); q = q + 1 {
    let qg = queries[q]
    let (dp_bushy, pairs_b, evals_b) = run_dpccp(qg, false)
    let sum_bushy = summarize_root_plan(qg, dp_bushy)
    if !sum_bushy.valid {
      return 0xDEAD0000UL | q.to_uint64()
    }

    // Compare bushy DPccp against left-deep-restricted baseline
    let (dp_ld, pairs_l, evals_l) = run_dpccp(qg, true)
    let sum_ld = summarize_root_plan(qg, dp_ld)
    if !sum_ld.valid || sum_bushy.total_cost > sum_ld.total_cost + 1.0e-6 {
      return 0xDEAD1000UL | q.to_uint64()
    }

    hash = fnv_u64(hash, sum_bushy.signature)
    hash = fnv_u64(hash, sum_bushy.total_cost.to_uint64())
    hash = fnv_u64(hash, sum_bushy.root_rows.to_uint64())
    hash = fnv_u64(hash, sum_bushy.bushy_nodes.to_uint64())
    hash = fnv_u64(hash, sum_bushy.tree_depth.to_uint64())
    hash = fnv_u64(hash, (sum_bushy.hash_joins * 13 + sum_bushy.grace_joins * 31 + sum_bushy.merge_joins * 47 + sum_bushy.inlj_joins * 61).to_uint64())
    hash = fnv_u64(hash, (sum_bushy.sort_enforcers * 7 + sum_bushy.index_scans * 11 + sum_bushy.seq_scans * 17).to_uint64())
    hash = fnv_u64(hash, pairs_b.to_uint64())
    hash = fnv_u64(hash, evals_b.to_uint64())
    hash = fnv_u64(hash, sum_ld.total_cost.to_uint64())
    hash = fnv_u64(hash, pairs_l.to_uint64())
    hash = fnv_u64(hash, evals_l.to_uint64())
  }
  hash
}
