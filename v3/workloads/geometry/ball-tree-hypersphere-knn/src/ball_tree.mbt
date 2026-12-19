///| Wasm 3.0 try_table/throw query guard from ball_exn.wat
extern "wasm" fn ball_exn_validate_query(
  dim : Int,
  exp_dim : Int,
  k : Int,
  n : Int,
  probe : Double,
) -> Int = "env" "ball_exn_validate_query"

///|
pub fn dist_sq(a : FixedArray[Double], b : FixedArray[Double], dim : Int) -> Double {
  let mut s = 0.0
  for d = 0; d < dim; d = d + 1 {
    let diff = a[d] - b[d]
    s = s + diff * diff
  }
  s
}

///| Compute centroid and tight enclosing hypersphere radius for an index subset
fn compute_bounding_ball(
  points : Array[FixedArray[Double]],
  indices : Array[Int],
  start : Int,
  end : Int,
  dim : Int,
) -> (FixedArray[Double], Double) {
  let count = (end - start).to_double()
  let center = FixedArray::make(dim, 0.0)
  for i = start; i < end; i = i + 1 {
    let p = points[indices[i]]
    for d = 0; d < dim; d = d + 1 {
      center[d] = center[d] + p[d]
    }
  }
  let inv = 1.0 / count
  for d = 0; d < dim; d = d + 1 {
    center[d] = center[d] * inv
  }
  let mut max_r2 = 0.0
  for i = start; i < end; i = i + 1 {
    let r2 = dist_sq(center, points[indices[i]], dim)
    if r2 > max_r2 {
      max_r2 = r2
    }
  }
  (center, max_r2.sqrt())
}

///| Pick furthest point from `ref_idx` inside indices[start..end)
fn furthest_from(
  points : Array[FixedArray[Double]],
  indices : Array[Int],
  start : Int,
  end : Int,
  ref_pt : FixedArray[Double],
  dim : Int,
) -> Int {
  let mut best_pos = start
  let mut best_d2 = -1.0
  for i = start; i < end; i = i + 1 {
    let d2 = dist_sq(ref_pt, points[indices[i]], dim)
    if d2 > best_d2 {
      best_d2 = d2
      best_pos = i
    }
  }
  best_pos
}

///| Build Omohundro Ball-Tree recursively using 2-pass approximate diameter split
pub fn build_ball_tree(
  points : Array[FixedArray[Double]],
  dim : Int,
  leaf_size : Int,
) -> BallNode {
  let n = points.length()
  let indices : Array[Int] = Array::makei(n, fn(i) { i })
  build_subtree(points, indices, 0, n, dim, leaf_size)
}

///|
fn build_subtree(
  points : Array[FixedArray[Double]],
  indices : Array[Int],
  start : Int,
  end : Int,
  dim : Int,
  leaf_size : Int,
) -> BallNode {
  let count = end - start
  let (center, radius) = compute_bounding_ball(points, indices, start, end, dim)

  if count <= leaf_size || radius < 1.0e-12 {
    let leaf_ids : Array[Int] = Array::makei(count, fn(i) { indices[start + i] })
    return Leaf(center, radius, leaf_ids)
  }

  // Omohundro diameter-vector projection split
  let p_a_pos = furthest_from(points, indices, start, end, points[indices[start]], dim)
  let p_a = points[indices[p_a_pos]]
  let p_b_pos = furthest_from(points, indices, start, end, p_a, dim)
  let p_b = points[indices[p_b_pos]]

  let dir = FixedArray::make(dim, 0.0)
  for d = 0; d < dim; d = d + 1 {
    dir[d] = p_b[d] - p_a[d]
  }

  // Compute projections along (p_b - p_a) and sort index slice by projection
  let projs : Array[(Double, Int)] = []
  for i = start; i < end; i = i + 1 {
    let idx = indices[i]
    let p = points[idx]
    let mut dot = 0.0
    for d = 0; d < dim; d = d + 1 {
      dot = dot + (p[d] - center[d]) * dir[d]
    }
    projs.push((dot, idx))
  }
  projs.sort_by(fn(a, b) {
    if a.0 < b.0 { -1 } else if a.0 > b.0 { 1 } else { a.1.compare(b.1) }
  })
  for i = 0; i < count; i = i + 1 {
    indices[start + i] = projs[i].1
  }

  let mid = start + count / 2
  let left = build_subtree(points, indices, start, mid, dim, leaf_size)
  let right = build_subtree(points, indices, mid, end, dim, leaf_size)
  Internal(center, radius, count, left, right)
}

///|
fn node_lower_bound(
  node : BallNode,
  query : FixedArray[Double],
  dim : Int,
) -> Double {
  let (center, radius) = match node {
    Leaf(c, r, _) => (c, r)
    Internal(c, r, _, _, _) => (c, r)
  }
  let d = dist_sq(query, center, dim).sqrt()
  let lb = d - radius
  if lb > 0.0 { lb } else { 0.0 }
}

///|
fn search_knn_rec(
  node : BallNode,
  points : Array[FixedArray[Double]],
  query : FixedArray[Double],
  dim : Int,
  k : Int,
  heap : @priority_queue.PriorityQueue[Neighbor],
  stats : SearchStats,
  lb_self : Double,
) -> Unit {
  if heap.length() == k {
    match heap.peek() {
      Some(top) => {
        if lb_self * lb_self >= top.dist2 {
          stats.nodes_pruned = stats.nodes_pruned + 1
          return
        }
      }
      None => ()
    }
  }
  stats.nodes_visited = stats.nodes_visited + 1

  match node {
    Leaf(_, _, ids) => {
      stats.leaves_scanned = stats.leaves_scanned + 1
      for i = 0; i < ids.length(); i = i + 1 {
        let idx = ids[i]
        let d2 = dist_sq(query, points[idx], dim)
        if heap.length() < k {
          heap.push({ dist2: d2, point_idx: idx })
        } else {
          match heap.peek() {
            Some(top) => {
              if d2 < top.dist2 {
                ignore(heap.pop())
                heap.push({ dist2: d2, point_idx: idx })
              }
            }
            None => ()
          }
        }
      }
    }
    Internal(_, _, _, left, right) => {
      let lb_l = node_lower_bound(left, query, dim)
      let lb_r = node_lower_bound(right, query, dim)
      if lb_l <= lb_r {
        search_knn_rec(left, points, query, dim, k, heap, stats, lb_l)
        search_knn_rec(right, points, query, dim, k, heap, stats, lb_r)
      } else {
        search_knn_rec(right, points, query, dim, k, heap, stats, lb_r)
        search_knn_rec(left, points, query, dim, k, heap, stats, lb_l)
      }
    }
  }
}

///| Execute validated k-NN query using both Wasm 3.0 try_table/throw guard and MoonBit suberror
pub fn query_knn(
  tree : BallNode,
  points : Array[FixedArray[Double]],
  query : FixedArray[Double],
  expected_dim : Int,
  k : Int,
  stats : SearchStats,
) -> Array[Neighbor] raise BallQueryError {
  let probe = if query.length() > 0 { query[0] } else { 0.0 }
  let guard_rc = ball_exn_validate_query(
    query.length(),
    expected_dim,
    k,
    points.length(),
    probe,
  )
  if guard_rc < 0 {
    if guard_rc <= -300 {
      raise NonFiniteCoordinate
    } else if guard_rc <= -200 {
      raise InvalidK(k)
    } else {
      raise DimensionMismatch(query.length(), expected_dim)
    }
  }
  for d = 0; d < expected_dim; d = d + 1 {
    let v = query[d]
    if v != v || v.abs() > 1.0e12 {
      raise NonFiniteCoordinate
    }
  }

  let heap : @priority_queue.PriorityQueue[Neighbor] = @priority_queue.PriorityQueue::from_array([])
  let lb0 = node_lower_bound(tree, query, expected_dim)
  search_knn_rec(tree, points, query, expected_dim, k, heap, stats, lb0)

  let res : Array[Neighbor] = []
  while !heap.is_empty() {
    match heap.pop() {
      Some(nb) => res.push(nb)
      None => break
    }
  }
  res.rev_in_place()
  res
}

///| Brute-force reference k-NN for exactness verification
pub fn brute_force_knn(
  points : Array[FixedArray[Double]],
  query : FixedArray[Double],
  dim : Int,
  k : Int,
) -> Array[Neighbor] {
  let all : Array[Neighbor] = Array::makei(points.length(), fn(i) {
    { dist2: dist_sq(query, points[i], dim), point_idx: i }
  })
  all.sort()
  let out : Array[Neighbor] = []
  for i = 0; i < k && i < all.length(); i = i + 1 {
    out.push(all[i])
  }
  out
}
