fn fnv1a64(h_in : UInt64, v : UInt64) -> UInt64 {
  let mut h = h_in
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    h = (h ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  h
}

pub fn benchmark() -> UInt64 {
  let surf = FixedArray::make(grid_cols, 0UL)
  let solid = FixedArray::make(grid_cols, 0UL)
  let mut h = 14695981039346656037UL

  // 1. Subdivided icosphere (R = 23.0 -> analytic vol = 4/3 * pi * 23^3 ~= 50,965 voxels)
  let sphere = build_icosphere(31.5, 31.5, 31.5, 23.0, 2)
  voxelize_surface_conservative(sphere, surf)
  voxelize_solid_watertight(sphere, solid)
  if !verify_vertices_on_surface(sphere, surf) {
    return 0xDEAD0001UL
  }
  let surf_cnt_s = count_occupied(surf)
  let solid_cnt_s = count_occupied(solid)
  // Subdiv=2 icosphere has slightly less volume than smooth sphere (~0.97 * 50965 ~= 49400)
  if surf_cnt_s < 4000 || solid_cnt_s < 46000 || solid_cnt_s > 53000 {
    return 0xDEAD0002UL
  }

  h = fnv1a64(h, surf_cnt_s.to_uint64())
  h = fnv1a64(h, solid_cnt_s.to_uint64())
  for i = 0; i < grid_cols; i = i + 1 {
    if surf[i] != 0UL || solid[i] != 0UL {
      h = fnv1a64(h, surf[i] ^ (solid[i] * 0x9E3779B97F4A7C15UL))
    }
  }

  // 2. Tilted torus (R = 16.0, r = 7.0 -> analytic vol = 2 * pi^2 * 16 * 49 ~= 15,475 voxels)
  let torus = build_torus(31.5, 31.5, 31.5, 16.0, 7.0, 28, 16)
  voxelize_surface_conservative(torus, surf)
  voxelize_solid_watertight(torus, solid)
  if !verify_vertices_on_surface(torus, surf) {
    return 0xDEAD0003UL
  }
  let surf_cnt_t = count_occupied(surf)
  let solid_cnt_t = count_occupied(solid)
  if surf_cnt_t < 2000 || solid_cnt_t < 13000 || solid_cnt_t > 17000 {
    return 0xDEAD0004UL
  }

  h = fnv1a64(h, surf_cnt_t.to_uint64())
  h = fnv1a64(h, solid_cnt_t.to_uint64())
  for i = 0; i < grid_cols; i = i + 1 {
    if surf[i] != 0UL || solid[i] != 0UL {
      h = fnv1a64(h, surf[i] ^ (solid[i] * 0xBF58476D1CE4E5B9UL))
    }
  }

  h
}
