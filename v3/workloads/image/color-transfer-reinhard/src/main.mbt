pub fn benchmark() -> UInt64 {
  let target_rgb = synthesize_target_cool()
  let ref_rgb = synthesize_reference_warm()

  // Stage 1: Reinhard l-alpha-beta decorrelated color transfer
  let target_lab = rgb_to_lab(target_rgb)
  let ref_lab = rgb_to_lab(ref_rgb)
  let reinhard_lab = reinhard_lab_transfer(target_lab, ref_lab)
  let reinhard_rgb = lab_to_rgb(reinhard_lab)

  // Stage 2: Iterative 3D Sliced Wasserstein optimal transport refinement
  let (ot_rgb, w2_init, w2_final) = sliced_wasserstein_transfer(reinhard_rgb, ref_rgb, 12)

  // Invariant: Sliced Wasserstein distance must strictly decrease after OT refinement
  if !(w2_final < w2_init * 0.65) {
    return 0xDEAD0001UL | m_round_i(w2_final * 10000.0).to_uint64()
  }

  let buf = Buffer()
  buf.write_int_le(m_round_i(w2_init * 100000.0))
  buf.write_int_le(m_round_i(w2_final * 100000.0))

  for i = 0; i < ot_rgb.length(); i = i + 1 {
    let p = ot_rgb[i]
    let r = m_round_i(p.c0 * 255.0)
    let g = m_round_i(p.c1 * 255.0)
    let b = m_round_i(p.c2 * 255.0)
    buf.write_byte(r.to_byte())
    buf.write_byte(g.to_byte())
    buf.write_byte(b.to_byte())
  }

  let mut hash = 14695981039346656037UL
  let bytes = buf.to_bytes()
  for i = 0; i < bytes.length(); i = i + 1 {
    hash = fnv_u64(hash, bytes[i].to_uint64())
  }
  hash
}
