pub fn benchmark() -> UInt64 {
  let mut acc = 14695981039346656037UL

  // Network 1: 24x24 (576 nodes) asymmetric urban road grid with river bridges
  let g1 = build_urban_road_network(24, 24, 0x4348555242414E31UL)
  let ch1 = preprocess_ch(g1)
  acc = fnv1a_u64(acc, ch1.shortcut_count.to_uint64())

  let mut rng = 0x1122334455667788UL
  for q = 0; q < 64; q = q + 1 {
    rng = splitmix64(rng)
    let s = (rng % g1.n.to_uint64()).to_int()
    rng = splitmix64(rng)
    let t = (rng % g1.n.to_uint64()).to_int()
    let res = query_ch(ch1, s, t)
    if q < 10 {
      let ref_d = baseline_dijkstra(g1, s, t)
      if res.dist != ref_d {
        return 0xDEAD000100000000UL | q.to_uint64()
      }
    }
    acc = fnv1a_u64(acc, res.dist.to_uint64())
    acc = fnv1a_u64(acc, res.path_len.to_uint64())
    acc = fnv1a_u64(acc, res.path_hash)
  }

  // Network 2: 12-ring x 30-sector (361 nodes) radial highway graph
  let g2 = build_radial_highway_network(12, 30, 0x4348524144494132UL)
  let ch2 = preprocess_ch(g2)
  acc = fnv1a_u64(acc, ch2.shortcut_count.to_uint64())

  for q = 0; q < 64; q = q + 1 {
    rng = splitmix64(rng)
    let s = (rng % g2.n.to_uint64()).to_int()
    rng = splitmix64(rng)
    let t = (rng % g2.n.to_uint64()).to_int()
    let res = query_ch(ch2, s, t)
    if q < 10 {
      let ref_d = baseline_dijkstra(g2, s, t)
      if res.dist != ref_d {
        return 0xDEAD000200000000UL | q.to_uint64()
      }
    }
    acc = fnv1a_u64(acc, res.dist.to_uint64())
    acc = fnv1a_u64(acc, res.path_len.to_uint64())
    acc = fnv1a_u64(acc, res.path_hash)
  }

  acc
}
