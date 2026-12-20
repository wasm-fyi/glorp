fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

fn quantize(v : Double) -> UInt64 {
  (v * 1000.0).to_int64().reinterpret_as_uint64()
}

pub fn benchmark() -> UInt64 {
  let mut hash = 14695981039346656037UL
  let sizes = [180, 220, 200, 190]

  for round = 0; round < 2; round = round + 1 {
    for kind = 0; kind < 4; kind = kind + 1 {
      let n = sizes[kind] + round * 40
      let seed = (round * 31 + kind * 73 + 7).to_uint64()
      let pts = generate_concave_cloud(kind, n, seed)
      let res = moreira_santos_concave_hull(pts, 5)
      if res.hull.length() < 3 {
        return 0xDEAD1000UL | kind.to_uint64()
      }
      let (area, perim) = polygon_area_and_perim(res.hull)
      hash = fnv1a_u64(hash, res.hull.length().to_uint64())
      hash = fnv1a_u64(hash, res.final_k.to_uint64())
      hash = fnv1a_u64(hash, res.steps.to_uint64())
      hash = fnv1a_u64(hash, quantize(area))
      hash = fnv1a_u64(hash, quantize(perim))
    }
  }
  hash
}
