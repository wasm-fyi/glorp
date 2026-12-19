///|
fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 29)
}

///|
fn hash_f64(h : UInt64, x : Double) -> UInt64 {
  let scaled = x * 1000000.0
  let clamped = if scaled > 1.0e15 {
    1.0e15
  } else if scaled < -1.0e15 {
    -1.0e15
  } else {
    scaled
  }
  fnv_mix(h, clamped.round().to_int64().reinterpret_as_uint64())
}

///|
pub fn benchmark() -> UInt64 {
  let dim = 16
  let n_pts = 1024
  let k = 8
  let points = generate_manifold_points(n_pts, dim, 12, 0x243f6a8885a308d3UL)
  let tree = build_ball_tree(points, dim, 16)

  let queries = generate_manifold_points(96, dim, 12, 0x13198a2e03707344UL)
  let stats : SearchStats = { nodes_visited: 0, nodes_pruned: 0, leaves_scanned: 0 }

  let mut h : UInt64 = 0xcbf29ce484222325UL
  let mut exact_matches = 0

  for qi = 0; qi < queries.length(); qi = qi + 1 {
    let q = queries[qi]
    try {
      let nbs = query_knn(tree, points, q, dim, k, stats)
      for j = 0; j < nbs.length(); j = j + 1 {
        h = fnv_mix(h, nbs[j].point_idx.to_uint64())
        h = hash_f64(h, nbs[j].dist2)
      }
      // Verify exactness against brute force on every 8th query
      if qi % 8 == 0 {
        let bf = brute_force_knn(points, q, dim, k)
        let mut ok = nbs.length() == bf.length()
        if ok {
          for j = 0; j < bf.length(); j = j + 1 {
            if (nbs[j].dist2 - bf[j].dist2).abs() > 1.0e-9 {
              ok = false
            }
          }
        }
        if ok {
          exact_matches = exact_matches + 1
        }
      }
    } catch {
      _ => h = fnv_mix(h, 0xdeadUL)
    }
  }

  // Exercise Wasm 3.0 try_table/throw exception guards on malformed edge queries
  let bad_dim_q = FixedArray::make(8, 1.0)
  let mut caught_errors = 0
  try {
    ignore(query_knn(tree, points, bad_dim_q, dim, k, stats))
  } catch {
    DimensionMismatch(_, _) => caught_errors = caught_errors + 1
    _ => ()
  }
  try {
    ignore(query_knn(tree, points, queries[0], dim, 0, stats))
  } catch {
    InvalidK(_) => caught_errors = caught_errors + 2
    _ => ()
  }
  let huge_q = FixedArray::make(dim, 1.0e15)
  try {
    ignore(query_knn(tree, points, huge_q, dim, k, stats))
  } catch {
    NonFiniteCoordinate => caught_errors = caught_errors + 4
    _ => ()
  }

  h = fnv_mix(h, exact_matches.to_uint64())
  h = fnv_mix(h, caught_errors.to_uint64())
  h = fnv_mix(h, stats.nodes_visited.to_uint64())
  h = fnv_mix(h, stats.nodes_pruned.to_uint64())
  h = fnv_mix(h, stats.leaves_scanned.to_uint64())
  h
}
