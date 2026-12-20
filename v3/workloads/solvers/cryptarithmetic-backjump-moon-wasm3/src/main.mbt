fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  let puzzles = [
    build_send_more_money(),
    build_base_ball_games(),
    build_cross_roads_danger(),
    build_donald_gerald_robert(),
    build_zebra_puzzle(),
  ]

  for idx = 0; idx < puzzles.length(); idx = idx + 1 {
    let p = puzzles[idx]
    let (ok, vals, stats) = solve_cbj(p)
    if !ok || !verify_puzzle(p, vals) {
      return 0xDEAD_0000_0000_0000UL | p.id.to_uint64()
    }
    h = fnv1a_u64(h, p.id.to_uint64())
    h = fnv1a_u64(h, stats.nodes.to_uint64())
    h = fnv1a_u64(h, stats.backjumps.to_uint64())
    h = fnv1a_u64(h, stats.levels_skipped.to_uint64())
    h = fnv1a_u64(h, stats.fc_pruned.to_uint64())
    for i = 0; i < vals.length(); i = i + 1 {
      h = fnv1a_u64(h, vals[i].to_uint64())
    }
  }
  h
}
