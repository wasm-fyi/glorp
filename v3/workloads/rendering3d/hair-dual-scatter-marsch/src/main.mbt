// Entry point for Chiang Hair BSDF + Zinke Dual-Scattering Fur Workload

fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

pub fn benchmark() -> UInt64 {
  let res = render_fur_showcase(64, 48)
  let bytes = res.rgba.to_bytes()
  let mut h : UInt64 = 14695981039346656037UL

  let n = bytes.length()
  for i = 0; i < n; i = i + 1 {
    h = fnv1a_u64(h, bytes[i].to_uint64())
  }

  h = fnv1a_u64(h, res.strand_hits.to_uint64())
  h = fnv1a_u64(h, res.body_hits.to_uint64())
  h = fnv1a_u64(h, res.dual_scatter_evals.to_uint64())
  h = fnv1a_u64(h, res.total_opacity_x1000.reinterpret_as_uint64())
  h
}
