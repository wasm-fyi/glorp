fn fnv1a64_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn run_mesh_case(mesh : Mesh, tables : ForsythTables) -> (Bool, UInt64) {
  let (_, pre_acmr32, pre_atvr32) = evaluate_fifo_cache(
    mesh.indices,
    mesh.num_verts,
    mesh.num_tris,
    32,
  )
  let pre_hash = triangle_multiset_hash(mesh.indices, mesh.num_tris)

  let opt = forsyth_optimize(mesh.indices, mesh.num_verts, mesh.num_tris, tables)
  let post_hash = triangle_multiset_hash(opt, mesh.num_tris)
  if pre_hash != post_hash {
    return (false, 0xDEAD0001UL)
  }

  let (misses32, post_acmr32, post_atvr32) = evaluate_fifo_cache(
    opt,
    mesh.num_verts,
    mesh.num_tris,
    32,
  )
  let (misses16, post_acmr16, _) = evaluate_fifo_cache(
    opt,
    mesh.num_verts,
    mesh.num_tris,
    16,
  )
  // Verify significant ACMR improvement over shuffled input
  if post_acmr32 >= pre_acmr32 {
    return (false, 0xDEAD0002UL)
  }

  let (fetch_opt, unique_verts) = optimize_vertex_fetch(
    opt,
    mesh.num_verts,
    mesh.num_tris,
  )

  let mut h = 14695981039346656037UL
  h = fnv1a64_u64(h, pre_acmr32.to_uint64())
  h = fnv1a64_u64(h, pre_atvr32.to_uint64())
  h = fnv1a64_u64(h, misses32.to_uint64())
  h = fnv1a64_u64(h, post_acmr32.to_uint64())
  h = fnv1a64_u64(h, post_atvr32.to_uint64())
  h = fnv1a64_u64(h, misses16.to_uint64())
  h = fnv1a64_u64(h, post_acmr16.to_uint64())
  h = fnv1a64_u64(h, unique_verts.to_uint64())
  h = fnv1a64_u64(h, post_hash)

  let total = mesh.num_tris * 3
  let stride = if total > 256 { total / 256 } else { 1 }
  let mut idx = 0
  while idx < total {
    h = fnv1a64_u64(h, opt[idx].to_uint64())
    h = fnv1a64_u64(h, fetch_opt[idx].to_uint64())
    idx = idx + stride
  }
  (true, h)
}

fn stage_torus(tables : ForsythTables) -> (Bool, UInt64) {
  run_mesh_case(make_torus_mesh(36, 36, 0x123456789ABCDEF0UL), tables)
}

fn stage_terrain_grid(tables : ForsythTables) -> (Bool, UInt64) {
  run_mesh_case(make_grid_mesh(32, 32, 0xCAFEBABEDEADBEEFUL), tables)
}

fn stage_multi_patch(tables : ForsythTables) -> (Bool, UInt64) {
  run_mesh_case(make_multi_component_mesh(12, 14, 0x0F1E2D3C4B5A6978UL), tables)
}

pub fn benchmark() -> UInt64 {
  let tables = build_forsyth_tables()
  let stages : FixedArray[(ForsythTables) -> (Bool, UInt64)] = [
    stage_torus,
    stage_terrain_grid,
    stage_multi_patch,
  ]
  let mut acc = 14695981039346656037UL
  for i = 0; i < stages.length(); i = i + 1 {
    let f = stages[i]
    let (ok, digest) = f(tables)
    if !ok {
      return digest
    }
    acc = fnv1a64_u64(acc, digest)
  }
  acc
}
