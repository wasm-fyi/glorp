// Entry point for Woodcock Delta-Tracking & Residual Ratio-Tracking Volume Tracer

fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

pub fn benchmark() -> UInt64 {
  let out = render_woodcock_volume(56, 42)
  let bytes = out.rgba.to_bytes()
  let mut h : UInt64 = 14695981039346656037UL

  let n = bytes.length()
  for i = 0; i < n; i = i + 1 {
    h = fnv1a_u64(h, bytes[i].to_uint64())
  }

  h = fnv1a_u64(h, out.stats.real_collisions.to_uint64())
  h = fnv1a_u64(h, out.stats.null_collisions.to_uint64())
  h = fnv1a_u64(h, out.stats.ratio_steps.to_uint64())
  h = fnv1a_u64(h, out.stats.macrocell_skips.to_uint64())
  h = fnv1a_u64(h, out.stats.scatter_bounces.to_uint64())
  h = fnv1a_u64(h, out.stats.transmittance_evals.to_uint64())
  h = fnv1a_u64(h, out.stats.sum_transmittance_x1000.reinterpret_as_uint64())

  // Fold majorant grid values
  let nm = out.vol.majorant_max.length()
  for i = 0; i < nm; i = i + 5 {
    h = fnv1a_u64(h, out.vol.majorant_max[i].reinterpret_as_uint64())
  }

  h
}
