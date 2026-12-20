fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

fn quantize_f64(v : Double) -> UInt64 {
  let scaled = (v * 1000.0).to_int64()
  scaled.reinterpret_as_uint64()
}

pub fn benchmark() -> UInt64 {
  let mut hash = 14695981039346656037UL
  let sizes = [250, 600, 1200, 2000]

  for round = 0; round < 3; round = round + 1 {
    for kind = 0; kind < 4; kind = kind + 1 {
      let n = sizes[kind] + round * 137
      let seed = (round * 17 + kind * 53 + 1).to_uint64()
      let pts = generate_cloud(kind, n, seed)

      let res = chan_convex_hull(pts)
      let ref_hull = canonicalize_hull(
        monotone_chain_slice(pts, 0, pts.length()),
      )
      let got_hull = canonicalize_hull(res.hull)

      // Exact equivalence check against O(n log n) reference hull
      if got_hull.length() != ref_hull.length() {
        return 0xDEAD1000UL | kind.to_uint64()
      }
      for i = 0; i < got_hull.length(); i = i + 1 {
        if !pt_eq(got_hull[i], ref_hull[i]) {
          return 0xDEAD2000UL | i.to_uint64()
        }
      }

      let (perim, area) = hull_perimeter_and_area(got_hull)
      hash = fnv1a_u64(hash, got_hull.length().to_uint64())
      hash = fnv1a_u64(hash, res.phases.to_uint64())
      hash = fnv1a_u64(hash, res.subhulls_built.to_uint64())
      hash = fnv1a_u64(hash, quantize_f64(perim))
      hash = fnv1a_u64(hash, quantize_f64(area))
    }
  }
  hash
}
