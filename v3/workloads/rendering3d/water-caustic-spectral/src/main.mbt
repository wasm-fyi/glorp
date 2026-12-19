fn fnv_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn build_spectral_bands() -> Array[SpectralBand] {
  // Cauchy dispersion + Beer-Lambert water absorption coefficients (red absorbs fastest, blue penetrates deepest)
  [
    { ior: 1.331, absorption: 0.36, rgb_weight: Vec3::new(1.0, 0.12, 0.02) },
    { ior: 1.335, absorption: 0.11, rgb_weight: Vec3::new(0.10, 0.92, 0.18) },
    { ior: 1.340, absorption: 0.04, rgb_weight: Vec3::new(0.02, 0.28, 0.98) },
    { ior: 1.345, absorption: 0.055, rgb_weight: Vec3::new(0.22, 0.05, 0.85) },
  ]
}

pub fn benchmark() -> UInt64 {
  let bands = build_spectral_bands()
  let sun_dir = Vec3::new(0.32, -0.89, 0.32).norm()
  let lightmap_res = 64
  let grid_n = 36

  let mut h = 14695981039346656037UL

  for frame = 0; frame < 3; frame = frame + 1 {
    let t = frame.to_double() * 0.75
    let tris = generate_water_mesh(grid_n, t)
    let st = render_caustic_frame(tris, lightmap_res, sun_dir, bands)

    h = fnv_u64(h, tris.length().to_uint64())
    h = fnv_u64(h, st.photons_cast.to_uint64())
    h = fnv_u64(h, st.photons_hit.to_uint64())
    h = fnv_u64(h, st.tir_events.to_uint64())
    h = fnv_u64(h, (st.total_energy * 1024.0).to_int64().reinterpret_as_uint64())

    // Box-filter + tonemap seabed composite digest
    for i = 0; i < lightmap_res * lightmap_res; i = i + 1 {
      let base = i * 3
      let r = st.lightmap[base] / (1.0 + st.lightmap[base])
      let g = st.lightmap[base + 1] / (1.0 + st.lightmap[base + 1])
      let b = st.lightmap[base + 2] / (1.0 + st.lightmap[base + 2])
      let qr = (r * 255.0 + 0.5).to_int().to_uint64()
      let qg = (g * 255.0 + 0.5).to_int().to_uint64()
      let qb = (b * 255.0 + 0.5).to_int().to_uint64()
      let packed = (qr << 16) | (qg << 8) | qb
      h = fnv_u64(h, packed)
    }
  }

  h
}
