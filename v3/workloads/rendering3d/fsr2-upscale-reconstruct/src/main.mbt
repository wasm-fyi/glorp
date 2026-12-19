// Entry point for FSR2 Spatiotemporal Lanczos Jitter Upscaler Workload

fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

pub fn benchmark() -> UInt64 {
  let lr_w = 48
  let lr_h = 36
  let hr_w = 96
  let hr_h = 72
  let ctx = Fsr2Context::new(lr_w, lr_h, hr_w, hr_h)

  // Accumulate 6 jittered animated frames from 48x36 -> 96x72
  for f = 0; f < 6; f = f + 1 {
    let gb = generate_gbuffer_frame(lr_w, lr_h, f)
    ctx.accumulate_frame(gb, f)
  }

  let rgba = apply_rcas_and_tonemap(ctx, 0.72)
  let bytes = rgba.to_bytes()
  let mut h : UInt64 = 14695981039346656037UL

  let n = bytes.length()
  for i = 0; i < n; i = i + 1 {
    h = fnv1a_u64(h, bytes[i].to_uint64())
  }

  h = fnv1a_u64(h, ctx.stats.disoccluded_pixels.to_uint64())
  h = fnv1a_u64(h, ctx.stats.reactive_pixels.to_uint64())
  h = fnv1a_u64(h, ctx.stats.clipped_history_samples.to_uint64())
  h = fnv1a_u64(h, ctx.stats.dilated_edge_pixels.to_uint64())
  h = fnv1a_u64(h, ctx.stats.rcas_sharpened_pixels.to_uint64())
  h = fnv1a_u64(h, ctx.stats.mean_history_luma_x1000.reinterpret_as_uint64())
  h
}
