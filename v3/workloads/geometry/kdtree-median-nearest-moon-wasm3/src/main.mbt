fn fnv1a64_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn splitmix64(state : UInt64) -> (UInt64, UInt64) {
  let s = state + 0x9e3779b97f4a7c15UL
  let mut z = s
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  (s, z ^ (z >> 31))
}

fn gen_clustered_cloud(
  count : Int,
  dim : Int,
  clusters : Int,
  seed : UInt64,
) -> FixedArray[Double] {
  let pts = FixedArray::make(count * dim, 0.0)
  let centers = FixedArray::make(clusters * dim, 0.0)
  let mut st = seed
  for c = 0; c < clusters * dim; c = c + 1 {
    let (ns, r) = splitmix64(st)
    st = ns
    centers[c] = ((r & 0xFFFFUL).to_double() / 65535.0 - 0.5) * 16.0
  }
  for i = 0; i < count; i = i + 1 {
    let c = i % clusters
    for d = 0; d < dim; d = d + 1 {
      let (ns, r) = splitmix64(st)
      st = ns
      let off = ((r & 0xFFFFUL).to_double() / 65535.0 - 0.5) * 2.4
      pts[i * dim + d] = centers[c * dim + d] + off
    }
  }
  pts
}

fn brute_kth_dist2(
  pts : FixedArray[Double],
  count : Int,
  dim : Int,
  query : FixedArray[Double],
  k : Int,
) -> (Double, Double) {
  let best = FixedArray::make(k, 1.0e30)
  for i = 0; i < count; i = i + 1 {
    let mut d2 = 0.0
    for d = 0; d < dim; d = d + 1 {
      let diff = query[d] - pts[i * dim + d]
      d2 = d2 + diff * diff
    }
    if d2 < best[k - 1] {
      let mut p = k - 1
      while p > 0 && d2 < best[p - 1] {
        best[p] = best[p - 1]
        p = p - 1
      }
      best[p] = d2
    }
  }
  (best[0], best[k - 1])
}

fn run_cloud_benchmark(
  count : Int,
  dim : Int,
  clusters : Int,
  num_queries : Int,
  k : Int,
  radius : Double,
  seed : UInt64,
) -> (Bool, UInt64) {
  let pts = gen_clustered_cloud(count, dim, clusters, seed)
  let tree = FlatKdTree::build(pts, dim, count)
  let heap = KnnMaxHeap::new(k)
  let q = FixedArray::make(dim, 0.0)
  let mut st = seed ^ 0xA5A55A5AF0F00F0FUL
  let mut hash = 14695981039346656037UL
  let r2 = radius * radius
  let mut total_rad_hits = 0

  for qi = 0; qi < num_queries; qi = qi + 1 {
    for d = 0; d < dim; d = d + 1 {
      let (ns, r) = splitmix64(st)
      st = ns
      q[d] = ((r & 0xFFFFUL).to_double() / 65535.0 - 0.5) * 16.0
    }
    tree.knn_search(q, heap)
    if heap.size != k {
      return (false, 0xDEAD0001UL)
    }

    // Cross-check every 8th query against exact brute-force distances
    if (qi & 7) == 0 {
      let (exact_min, exact_kth) = brute_kth_dist2(pts, count, dim, q, k)
      if (heap.dists[0] - exact_min).abs() > 1.0e-9 ||
        (heap.dists[k - 1] - exact_kth).abs() > 1.0e-9 {
        return (false, 0xDEAD0002UL)
      }
    }

    let (rad_cnt, rad_sum) = tree.radius_count_sum(q, r2)
    total_rad_hits = total_rad_hits + rad_cnt
    hash = fnv1a64_u64(hash, heap.ids[0].to_uint64())
    hash = fnv1a64_u64(hash, heap.ids[k - 1].to_uint64())
    hash = fnv1a64_u64(hash, (heap.dists[0] * 10000.0).to_int64().reinterpret_as_uint64())
    hash = fnv1a64_u64(hash, (heap.dists[k - 1] * 10000.0).to_int64().reinterpret_as_uint64())
    hash = fnv1a64_u64(hash, rad_cnt.to_uint64())
    hash = fnv1a64_u64(hash, (rad_sum * 1000.0).to_int64().reinterpret_as_uint64())
  }

  hash = fnv1a64_u64(hash, total_rad_hits.to_uint64())
  (true, hash)
}

fn stage_3d_knn8() -> (Bool, UInt64) {
  run_cloud_benchmark(1400, 3, 24, 240, 8, 1.8, 0x1234567890ABCDEFUL)
}

fn stage_4d_knn12() -> (Bool, UInt64) {
  run_cloud_benchmark(1200, 4, 20, 180, 12, 2.2, 0x0F1E2D3C4B5A6978UL)
}

fn stage_3d_dense_knn16() -> (Bool, UInt64) {
  run_cloud_benchmark(1800, 3, 16, 200, 16, 1.4, 0xCAFEBABE13572468UL)
}

pub fn benchmark() -> UInt64 {
  let stages : FixedArray[() -> (Bool, UInt64)] = [
    stage_3d_knn8,
    stage_4d_knn12,
    stage_3d_dense_knn16,
  ]
  let mut acc = 14695981039346656037UL
  for i = 0; i < stages.length(); i = i + 1 {
    let f = stages[i]
    let (ok, digest) = f()
    if !ok {
      return digest
    }
    acc = fnv1a64_u64(acc, digest)
  }
  acc
}
