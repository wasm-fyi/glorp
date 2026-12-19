// Entry point for DDGI Octahedral Irradiance Probes Workload

fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

pub fn benchmark() -> UInt64 {
  let out = render_ddgi_scene(64, 48)
  let bytes = out.rgba.to_bytes()
  let mut h : UInt64 = 14695981039346656037UL

  let n = bytes.length()
  for i = 0; i < n; i = i + 1 {
    h = fnv1a_u64(h, bytes[i].to_uint64())
  }

  // Fold probe atlas statistics and DDGI telemetry
  h = fnv1a_u64(h, out.grid.rays_traced.to_uint64())
  h = fnv1a_u64(h, out.grid.backface_hits.to_uint64())
  h = fnv1a_u64(h, out.grid.probes_relocated.to_uint64())
  h = fnv1a_u64(h, out.grid.probes_disabled.to_uint64())
  h = fnv1a_u64(h, out.indirect_pixels.to_uint64())
  h = fnv1a_u64(h, out.mean_luma_x1000.reinterpret_as_uint64())

  // Fold sampled irradiance & visibility atlas texels
  let irr_len = out.grid.irr_r.length()
  for i = 0; i < irr_len; i = i + 17 {
    h = fnv1a_u64(h, out.grid.irr_r[i].reinterpret_as_uint64())
    h = fnv1a_u64(h, out.grid.irr_g[i].reinterpret_as_uint64())
    h = fnv1a_u64(h, out.grid.irr_b[i].reinterpret_as_uint64())
  }
  let vis_len = out.grid.vis_d.length()
  for i = 0; i < vis_len; i = i + 29 {
    h = fnv1a_u64(h, out.grid.vis_d[i].reinterpret_as_uint64())
    h = fnv1a_u64(h, out.grid.vis_d2[i].reinterpret_as_uint64())
  }

  h
}
