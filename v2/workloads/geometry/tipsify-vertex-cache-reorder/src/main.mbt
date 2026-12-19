fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn tri_set_checksum(indices : FixedArray[Int], num_tris : Int) -> (UInt64, UInt64) {
  let mut xor_h = 0UL
  let mut sum_h = 0UL
  for t = 0; t < num_tris; t = t + 1 {
    let a = indices[t * 3 + 0].to_uint64()
    let b = indices[t * 3 + 1].to_uint64()
    let c = indices[t * 3 + 2].to_uint64()
    let mut h = 14695981039346656037UL
    h = fnv1a_u64(h, a)
    h = fnv1a_u64(h, b)
    h = fnv1a_u64(h, c)
    xor_h = xor_h ^ h
    sum_h = sum_h + h
  }
  (xor_h, sum_h)
}

pub fn benchmark() -> UInt64 {
  let meshes : Array[TriMesh] = [
    make_grid_mesh(48, 48, 0x1234_5678_9ABC_DEF0UL),
    make_torus_mesh(40, 24, 0xCAFE_BABE_DEAD_BEEFUL),
  ]

  let cache_size = 16
  let mut hash = 14695981039346656037UL

  for m = 0; m < meshes.length(); m = m + 1 {
    let mesh = meshes[m]
    let (misses_before, acmr_before) = compute_acmr(mesh.indices, mesh.num_tris, cache_size)
    let reordered = tipsify_reorder(mesh, cache_size)
    let (misses_after, acmr_after) = compute_acmr(reordered, mesh.num_tris, cache_size)

    // Verify exact triangle-set preservation
    let (xb, sb) = tri_set_checksum(mesh.indices, mesh.num_tris)
    let (xa, sa) = tri_set_checksum(reordered, mesh.num_tris)
    if xb != xa || sb != sa {
      return 0xBAD71B01UL | m.to_uint64()
    }

    // Verify significant ACMR reduction (regular grid/torus optimizes down to ~0.55 - 0.72)
    if acmr_after >= 0.78 || acmr_after >= 0.65 * acmr_before {
      return 0xBAD71B02UL | m.to_uint64()
    }

    hash = fnv1a_u64(hash, misses_before.to_uint64())
    hash = fnv1a_u64(hash, misses_after.to_uint64())
    hash = fnv1a_u64(hash, (acmr_after * 100000.0).to_int().to_uint64())
    for i = 0; i < mesh.num_tris * 3; i = i + 9 {
      hash = fnv1a_u64(hash, reordered[i].to_uint64())
    }
  }

  hash
}
