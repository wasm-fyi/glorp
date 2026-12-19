pub fn benchmark() -> UInt64 {
  let img = synthesize_edge_scene()
  let chains_fine = run_devernay(img, 1.1, 4.0, 12.0)
  let chains_coarse = run_devernay(img, 1.7, 3.0, 10.0)

  if chains_fine.length() < 3 || chains_coarse.length() < 3 {
    return 0xDEAD0001UL | chains_fine.length().to_uint64()
  }

  let mut hash = 14695981039346656037UL
  let all_scales = [chains_fine, chains_coarse]
  for s = 0; s < all_scales.length(); s = s + 1 {
    let chains = all_scales[s]
    hash = fnv_u64(hash, chains.length().to_uint64())
    for c = 0; c < chains.length(); c = c + 1 {
      let ch = chains[c]
      hash = fnv_u64(hash, ch.points.length().to_uint64())
      hash = fnv_u64(hash, if ch.closed { 1UL } else { 0UL })
      hash = fnv_u64(hash, m_round_i(ch.length * 1000.0).to_uint64())
      hash = fnv_u64(hash, m_round_i(ch.mean_grad * 1000.0).to_uint64())
      for p = 0; p < ch.points.length(); p = p + 1 {
        let pt = ch.points[p]
        hash = fnv_u64(hash, m_round_i(pt.sx * 10000.0).to_uint64())
        hash = fnv_u64(hash, m_round_i(pt.sy * 10000.0).to_uint64())
        hash = fnv_u64(hash, m_round_i(pt.modg * 1000.0).to_uint64())
      }
    }
  }
  hash
}
