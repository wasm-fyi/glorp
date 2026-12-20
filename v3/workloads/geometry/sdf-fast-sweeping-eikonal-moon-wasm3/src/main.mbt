fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

pub fn benchmark() -> UInt64 {
  let h = 2.0 / (GRID_N - 1).to_double()
  let grid = EikonalGrid::new(h)

  // 1. Solve Eikonal SDF for an analytic sphere and validate against exact distance
  seed_sphere(grid, 0.55)
  fast_sweep_8(grid, 2)

  let mut max_sphere_err = 0.0
  for k = 0; k < GRID_N; k = k + 1 {
    let z = coord_of(k, h)
    for j = 0; j < GRID_N; j = j + 1 {
      let y = coord_of(j, h)
      for i = 0; i < GRID_N; i = i + 1 {
        let x = coord_of(i, h)
        let exact = abs_f((x * x + y * y + z * z).sqrt() - 0.55)
        let err = abs_f(grid.u[grid_idx(i, j, k)] - exact)
        if err > max_sphere_err {
          max_sphere_err = err
        }
      }
    }
  }
  // 1st-order Godunov error on 24^3 grid should be well under 1.5 * h
  if max_sphere_err > 1.5 * h {
    return 0xBADE1001UL
  }

  let mut hash = 14695981039346656037UL
  for idx = 0; idx < GRID_SIZE; idx = idx + 8 {
    let signed_u = grid.u[idx] * grid.sign[idx].to_double()
    let q = (signed_u * 8192.0).to_int().to_uint64()
    hash = fnv1a_u64(hash, q)
  }

  // 2. Solve Eikonal SDF for composite torus + sphere CSG shape
  seed_csg_torus_sphere(grid)
  fast_sweep_8(grid, 2)

  let res = mean_eikonal_residual(grid)
  if res > 0.08 {
    return 0xBADE1002UL
  }

  for idx = 0; idx < GRID_SIZE; idx = idx + 4 {
    let signed_u = grid.u[idx] * grid.sign[idx].to_double()
    let q = (signed_u * 8192.0).to_int().to_uint64()
    hash = fnv1a_u64(hash, q)
  }
  hash = fnv1a_u64(hash, (res * 100000.0).to_int().to_uint64())
  hash = fnv1a_u64(hash, (max_sphere_err * 100000.0).to_int().to_uint64())
  hash
}
