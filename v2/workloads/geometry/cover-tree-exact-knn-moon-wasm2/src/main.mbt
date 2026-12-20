// Benchmark entrypoint: Beygelzimer Multi-Scale Cover Tree Exact k-NN Index

fn fnv_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn fnv_f64(h : UInt64, x : Double) -> UInt64 {
  let q = (x * 1000000.0).to_int64()
  fnv_u64(h, q.reinterpret_as_uint64())
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  // 1. Build 900-point 8D low-intrinsic-dimension manifold point cloud
  let cloud = generate_manifold_cloud(900, 8, 0xC0AE_77EE_1234_5678UL)
  let tree = CoverTree::new()
  for i = 0; i < cloud.length(); i = i + 1 {
    tree.insert(cloud[i])
  }
  tree.finalize_bounds()

  h = fnv_u64(h, tree.size.to_int64().reinterpret_as_uint64())
  h = fnv_u64(h, tree.min_level.to_int64().reinterpret_as_uint64())
  h = fnv_u64(h, tree.max_level.to_int64().reinterpret_as_uint64())

  // 2. Verify all Beygelzimer covering and separation invariants
  let (inv_ok, cov_checks, sep_checks) = verify_cover_invariants(tree)
  if !inv_ok {
    return 0xDEAD0001UL
  }
  h = fnv_u64(h, cov_checks.to_int64().reinterpret_as_uint64())
  h = fnv_u64(h, sep_checks.to_int64().reinterpret_as_uint64())

  // 3. Query k-NN (k = 1, 5, 12) on 48 query points and verify exactness against brute-force oracle
  let queries = generate_manifold_cloud(48, 8, 0x9988_7766_5544_3322UL)
  let ks = [1, 5, 12]
  for qi = 0; qi < queries.length(); qi = qi + 1 {
    let q = queries[qi]
    for ki = 0; ki < ks.length(); ki = ki + 1 {
      let k = ks[ki]
      let ct_res = tree.knn(q, k)
      if ct_res.length() != k {
        return 0xDEAD0002UL
      }
      // Verify exact match against brute-force on first 16 queries
      if qi < 16 {
        let bf_res = brute_force_knn(cloud, q, k)
        for j = 0; j < k; j = j + 1 {
          let diff = (ct_res[j].dist - bf_res[j].dist).abs()
          if diff > 1.0e-9 {
            return 0xDEAD0003UL
          }
        }
      }
      for j = 0; j < k; j = j + 1 {
        h = fnv_u64(h, ct_res[j].id.to_int64().reinterpret_as_uint64())
        h = fnv_f64(h, ct_res[j].dist)
      }
    }
  }

  let buf = Buffer()
  buf.write_uint64_le(h)
  let b = buf.to_bytes()
  for i = 0; i < b.length(); i = i + 1 {
    h = fnv_u64(h, b[i].to_uint64())
  }
  h
}
