// Entry point for Belcour Airy-Summation Thin-Film Interference BRDF Workload

fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

pub fn benchmark() -> UInt64 {
  let out = render_thinfilm_showcase(48, 36)
  let bytes = out.rgba.to_bytes()
  let mut h : UInt64 = 14695981039346656037UL

  let n = bytes.length()
  for i = 0; i < n; i = i + 1 {
    h = fnv1a_u64(h, bytes[i].to_uint64())
  }

  h = fnv1a_u64(h, out.bubble_pixels.to_uint64())
  h = fnv1a_u64(h, out.oil_pixels.to_uint64())
  h = fnv1a_u64(h, out.metal_pixels.to_uint64())
  h = fnv1a_u64(h, out.mean_irid_x1000.reinterpret_as_uint64())
  h
}
