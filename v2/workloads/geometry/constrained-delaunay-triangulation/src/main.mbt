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
  let steiner_counts = [80, 110, 95]

  for round = 0; round < 2; round = round + 1 {
    for kind = 0; kind < 3; kind = kind + 1 {
      let seed = (round * 41 + kind * 97 + 13).to_uint64()
      let spec = build_domain(kind, steiner_counts[kind] + round * 25, seed)
      let mesh = build_delaunay_cdt(spec)
      let (ok, stats) = analyze_and_verify_cdt(mesh, spec)
      if !ok {
        return 0xDEAD1000UL | (round * 16 + kind).to_uint64()
      }
      hash = fnv1a_u64(hash, stats.interior_tris.to_uint64())
      hash = fnv1a_u64(hash, stats.exterior_tris.to_uint64())
      hash = fnv1a_u64(hash, stats.flips_delaunay.to_uint64())
      hash = fnv1a_u64(hash, stats.flips_constraint.to_uint64())
      hash = fnv1a_u64(hash, quantize(stats.interior_area))
      hash = fnv1a_u64(hash, quantize(stats.min_angle_proxy * 1000.0))
    }
  }
  hash
}
