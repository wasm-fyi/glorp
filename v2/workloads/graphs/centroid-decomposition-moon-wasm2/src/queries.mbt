///|
const INF_DIST : Int = 1_000_000_000

///|
/// Dynamic closest-marked-node and exact total-distance oracle backed by
/// the centroid parent hierarchy.
pub struct DistanceOracle {
  decomp : CentroidDecomp
  best_dist : Array[Int]
  marked_count : Array[Int]
  dist_sum : Array[Int64]
  parent_contrib_sum : Array[Int64]
  is_marked : Array[Bool]
}

///|
pub fn DistanceOracle::new(decomp : CentroidDecomp) -> DistanceOracle {
  let n = decomp.n
  {
    decomp,
    best_dist: Array::make(n, INF_DIST),
    marked_count: Array::make(n, 0),
    dist_sum: Array::make(n, 0L),
    parent_contrib_sum: Array::make(n, 0L),
    is_marked: Array::make(n, false),
  }
}

///|
/// Marks vertex `u` as active, updating all centroid ancestors in O(log N).
pub fn DistanceOracle::mark(self : DistanceOracle, u : Int) -> Unit {
  if self.is_marked[u] {
    return
  }
  self.is_marked[u] = true
  let mut c = u
  let mut prev = -1
  while c != -1 {
    let lvl = self.decomp.c_level[c]
    let d = self.decomp.dist_to_anc[u][lvl]
    if d < self.best_dist[c] {
      self.best_dist[c] = d
    }
    self.marked_count[c] = self.marked_count[c] + 1
    self.dist_sum[c] = self.dist_sum[c] + d.to_int64()
    if prev != -1 {
      self.parent_contrib_sum[prev] = self.parent_contrib_sum[prev] +
        d.to_int64()
    }
    prev = c
    c = self.decomp.c_parent[c]
  }
}

///|
/// Returns the minimum weighted distance from `v` to any marked vertex.
pub fn DistanceOracle::query_closest(self : DistanceOracle, v : Int) -> Int {
  let mut ans = INF_DIST
  let mut c = v
  while c != -1 {
    let lvl = self.decomp.c_level[c]
    let d = self.decomp.dist_to_anc[v][lvl]
    if self.best_dist[c] < INF_DIST {
      let cand = self.best_dist[c] + d
      if cand < ans {
        ans = cand
      }
    }
    c = self.decomp.c_parent[c]
  }
  ans
}

///|
/// Returns the exact sum of weighted distances from `v` to all marked vertices.
pub fn DistanceOracle::query_total_dist(
  self : DistanceOracle,
  v : Int,
) -> Int64 {
  let mut total = self.dist_sum[v]
  let mut prev = v
  let mut c = self.decomp.c_parent[v]
  while c != -1 {
    let lvl = self.decomp.c_level[c]
    let d = self.decomp.dist_to_anc[v][lvl].to_int64()
    let other_cnt = (self.marked_count[c] - self.marked_count[prev]).to_int64()
    let other_sum = self.dist_sum[c] - self.parent_contrib_sum[prev]
    total = total + other_sum + other_cnt * d
    prev = c
    c = self.decomp.c_parent[c]
  }
  total
}
