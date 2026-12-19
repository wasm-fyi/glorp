// Entry point for Lumen Global Mesh-DF & Surface-Cache Card Raymarcher

fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

pub fn benchmark() -> UInt64 {
  let (rgba, scene) = render_lumen_frame(64, 48)
  let bytes = rgba.to_bytes()
  let mut h : UInt64 = 14695981039346656037UL

  let n = bytes.length()
  for i = 0; i < n; i = i + 1 {
    h = fnv1a_u64(h, bytes[i].to_uint64())
  }

  h = fnv1a_u64(h, scene.stats.mesh_sdf_steps.to_uint64())
  h = fnv1a_u64(h, scene.stats.global_sdf_steps.to_uint64())
  h = fnv1a_u64(h, scene.stats.surface_card_lookups.to_uint64())
  h = fnv1a_u64(h, scene.stats.soft_shadow_evals.to_uint64())
  h = fnv1a_u64(h, scene.stats.gi_rays_traced.to_uint64())
  h = fnv1a_u64(h, scene.stats.mean_card_luma_x1000.reinterpret_as_uint64())

  // Fold Global SDF clipmap samples
  let gsdf_len = scene.global_sdf.sdf.length()
  for i = 0; i < gsdf_len; i = i + 13 {
    h = fnv1a_u64(h, scene.global_sdf.sdf[i].reinterpret_as_uint64())
  }

  h
}
