///|
fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  // 8 x 3-player games + 8 x 4-player games across varied seeds
  for i = 0; i < 16; i = i + 1 {
    let np = if i < 8 { 3 } else { 4 }
    let seed = 0x4841_4E41_4249_0001UL + i.to_uint64() * 0x9E37_79B9UL
    let res = simulate_hanabi_game(np, seed)
    h = fnv_mix(h, res.score.to_uint64())
    h = fnv_mix(h, res.fuses_left.to_uint64())
    h = fnv_mix(h, res.plays.to_uint64())
    h = fnv_mix(h, res.clues_given.to_uint64())
    h = fnv_mix(h, res.finesses.to_uint64())
    h = fnv_mix(h, res.turns.to_uint64())
    h = fnv_mix(h, res.log_hash)
  }
  h
}
