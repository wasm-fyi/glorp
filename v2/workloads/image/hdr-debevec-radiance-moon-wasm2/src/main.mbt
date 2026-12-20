// ============================================================================
// Exported Benchmark Entrypoint: Debevec-Malik HDR Radiance Calibration (WasmGC)
// ============================================================================

fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

pub fn benchmark() -> UInt64 {
  let hdr_gt = generate_hdr_reference(48, 48)
  let stack = capture_exposure_stack(hdr_gt)
  let samples = select_stratified_samples(stack, 28)

  let res = calibrate_and_merge_hdr(hdr_gt, stack, samples)

  let mut checksum = 14695981039346656037UL

  // Fold recovered 256-entry camera response curves g(Z) for R, G, B
  for z = 0; z < 256; z = z + 1 {
    let qr = (res.g_r[z] * 1000.0 + 0.5).to_int()
    let qg = (res.g_g[z] * 1000.0 + 0.5).to_int()
    let qb = (res.g_b[z] * 1000.0 + 0.5).to_int()
    checksum = fnv_mix(checksum, qr.to_uint64())
    checksum = fnv_mix(checksum, qg.to_uint64())
    checksum = fnv_mix(checksum, qb.to_uint64())
  }

  // Fold merged HDR log-radiance map + tone-mapped RGB pixels
  let n = res.hdr.width * res.hdr.height
  for i = 0; i < n; i = i + 1 {
    let l_r = (@math.ln(res.hdr.r[i] + 1.0e-4) * 512.0 + 0.5).to_int()
    let l_g = (@math.ln(res.hdr.g[i] + 1.0e-4) * 512.0 + 0.5).to_int()
    let l_b = (@math.ln(res.hdr.b[i] + 1.0e-4) * 512.0 + 0.5).to_int()
    checksum = fnv_mix(checksum, l_r.to_uint64())
    checksum = fnv_mix(checksum, l_g.to_uint64())
    checksum = fnv_mix(checksum, l_b.to_uint64())

    let rgb = (res.tonemapped_rgb[i * 3 + 0] << 16) |
      (res.tonemapped_rgb[i * 3 + 1] << 8) |
      res.tonemapped_rgb[i * 3 + 2]
    checksum = fnv_mix(checksum, rgb.to_uint64())
  }

  checksum = fnv_mix(checksum, (res.mean_rad_err * 10000.0 + 0.5).to_int().to_uint64())
  checksum = fnv_mix(checksum, (res.mean_curve_err * 10000.0 + 0.5).to_int().to_uint64())

  checksum
}
