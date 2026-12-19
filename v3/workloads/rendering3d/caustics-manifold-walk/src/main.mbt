// Entry point for Specular Manifold Sampling (SMS) Caustics Renderer

fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

pub fn benchmark() -> UInt64 {
  let res = render_sms_caustics(52, 38)
  let bytes = res.rgba.to_bytes()
  let mut h : UInt64 = 14695981039346656037UL

  let n = bytes.length()
  for i = 0; i < n; i = i + 1 {
    h = fnv1a_u64(h, bytes[i].to_uint64())
  }

  // Fold SMS Newton-Raphson manifold convergence telemetry into checksum
  h = fnv1a_u64(h, res.stats.walks_attempted.to_uint64())
  h = fnv1a_u64(h, res.stats.walks_converged.to_uint64())
  h = fnv1a_u64(h, res.stats.one_bounce_hits.to_uint64())
  h = fnv1a_u64(h, res.stats.two_bounce_hits.to_uint64())
  h = fnv1a_u64(h, res.stats.newton_iters.to_uint64())
  h = fnv1a_u64(h, res.stats.errors_caught.to_uint64())
  h = fnv1a_u64(h, res.stats.unique_modes.to_uint64())
  h = fnv1a_u64(h, res.refined_pixels.to_uint64())
  h
}
