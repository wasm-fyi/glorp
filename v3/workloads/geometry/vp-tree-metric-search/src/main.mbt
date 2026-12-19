fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 29)
}

fn hash_f64_q(h : UInt64, x : Double) -> UInt64 {
  let q = (x * 100000.0).round().to_int64()
  fnv_mix(h, q.reinterpret_as_uint64())
}

struct Rng64 {
  mut s : UInt64
}

fn Rng64::next(self : Rng64) -> UInt64 {
  self.s = self.s + 0x9e3779b97f4a7c15UL
  let mut z = self.s
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn Rng64::next_unit(self : Rng64) -> Double {
  let v = (self.next() >> 11).to_double()
  v / 9007199254740992.0
}

fn brute_force_kth_dist(
  pts : Array[MetricPoint],
  query : MetricPoint,
  metric : MetricFn,
  k : Int,
) -> Double {
  let ds : Array[Double] = []
  for i = 0; i < pts.length(); i = i + 1 {
    ds.push(metric(query, pts[i]))
  }
  ds.sort()
  ds[k - 1]
}

fn run_suite(
  h_in : UInt64,
  pts : Array[MetricPoint],
  queries : Array[MetricPoint],
  metric : MetricFn,
  k : Int,
  radius : Double,
) -> (UInt64, Bool) {
  let tree = VPTree::build(pts, metric, 8)
  let mut h = h_in
  let mut total_visited = 0
  for q = 0; q < queries.length(); q = q + 1 {
    let qry = queries[q]
    let (res, visited) = tree.knn_search(qry, k)
    total_visited += visited
    if res.length() != k {
      return (0UL, false)
    }
    let expected_kth = brute_force_kth_dist(pts, qry, metric, k)
    if (res[k - 1].dist - expected_kth).abs() > 1.0e-9 {
      return (0UL, false)
    }
    let rcnt = tree.range_count(qry, radius)
    h = fnv_mix(h, rcnt.to_uint64())
    for i = 0; i < res.length(); i = i + 1 {
      h = fnv_mix(h, res[i].id.to_uint64())
      h = hash_f64_q(h, res[i].dist)
    }
  }
  h = fnv_mix(h, total_visited.to_uint64())
  (h, true)
}

pub fn benchmark() -> UInt64 {
  let rng : Rng64 = { s: 0x56504d6574726963UL }

  // 1. Spherical geodesic points (lat, lon) on S^2
  let geo_pts : Array[MetricPoint] = []
  for i = 0; i < 420; i = i + 1 {
    let lat = (rng.next_unit() - 0.5) * @math.PI
    let lon = (rng.next_unit() - 0.5) * 2.0 * @math.PI
    geo_pts.push({ id: i, coords: [lat, lon] })
  }
  let geo_q : Array[MetricPoint] = []
  for i = 0; i < 24; i = i + 1 {
    let lat = (rng.next_unit() - 0.5) * @math.PI
    let lon = (rng.next_unit() - 0.5) * 2.0 * @math.PI
    geo_q.push({ id: 1000 + i, coords: [lat, lon] })
  }

  // 2. Poincare disk hyperbolic points (r < 0.92)
  let hyp_pts : Array[MetricPoint] = []
  for i = 0; i < 380; i = i + 1 {
    let r = 0.92 * rng.next_unit().sqrt()
    let th = rng.next_unit() * 2.0 * @math.PI
    hyp_pts.push({ id: i, coords: [r * @math.cos(th), r * @math.sin(th)] })
  }
  let hyp_q : Array[MetricPoint] = []
  for i = 0; i < 24; i = i + 1 {
    let r = 0.88 * rng.next_unit().sqrt()
    let th = rng.next_unit() * 2.0 * @math.PI
    hyp_q.push({ id: 2000 + i, coords: [r * @math.cos(th), r * @math.sin(th)] })
  }

  // 3. 6D Minkowski L_1.5 feature vectors
  let mink_pts : Array[MetricPoint] = []
  for i = 0; i < 360; i = i + 1 {
    let v : Array[Double] = []
    for _d = 0; _d < 6; _d = _d + 1 {
      v.push(rng.next_unit() * 10.0 - 5.0)
    }
    mink_pts.push({ id: i, coords: v })
  }
  let mink_q : Array[MetricPoint] = []
  for i = 0; i < 20; i = i + 1 {
    let v : Array[Double] = []
    for _d = 0; _d < 6; _d = _d + 1 {
      v.push(rng.next_unit() * 10.0 - 5.0)
    }
    mink_q.push({ id: 3000 + i, coords: v })
  }

  let mut h = 14695981039346656037UL
  let (h1, ok1) = run_suite(h, geo_pts, geo_q, metric_geodesic, 7, 0.45)
  if !ok1 { return 0UL }
  h = h1

  let (h2, ok2) = run_suite(h, hyp_pts, hyp_q, metric_hyperbolic, 6, 1.35)
  if !ok2 { return 0UL }
  h = h2

  let (h3, ok3) = run_suite(h, mink_pts, mink_q, metric_minkowski_15, 8, 9.5)
  if !ok3 { return 0UL }
  h3
}
