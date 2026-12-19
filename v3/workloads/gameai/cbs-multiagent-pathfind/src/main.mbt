///|
fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  for sc = 0; sc < 4; sc = sc + 1 {
    let grid = build_scenario(sc)
    let res = solve_icbs(grid, 600)
    h = fnv_mix(h, if res.solved { 1UL } else { 0UL })
    h = fnv_mix(h, res.soc.to_uint64())
    h = fnv_mix(h, res.makespan.to_uint64())
    h = fnv_mix(h, res.ct_expanded.to_uint64())
    h = fnv_mix(h, res.bypasses.to_uint64())

    for a = 0; a < res.paths.length(); a = a + 1 {
      let p = res.paths[a]
      h = fnv_mix(h, p.length().to_uint64())
      for t = 0; t < p.length(); t = t + 1 {
        h = fnv_mix(h, p[t].to_uint64())
      }
    }
  }
  h
}
