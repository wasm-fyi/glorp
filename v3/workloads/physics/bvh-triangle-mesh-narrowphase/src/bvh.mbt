pub struct Triangle {
  a : Vec3
  b : Vec3
  c : Vec3
  normal : Vec3
  bounds : Aabb
  centroid : Vec3
}

pub fn Triangle::new(a : Vec3, b : Vec3, c : Vec3) -> Triangle {
  let ab = b.sub(a)
  let ac = c.sub(a)
  let normal = ab.cross(ac).normalized()
  let bounds = Aabb::from_tri(a, b, c)
  let centroid = a.add(b).add(c).scale(1.0 / 3.0)
  { a, b, c, normal, bounds, centroid }
}

pub struct BvhNodeData {
  bounds : Aabb
  is_leaf : Bool
  tri_indices : Array[Int]
  mut left : Int
  mut right : Int
  mut hit_next : Int
  mut miss_next : Int
}

pub struct StaticMeshBvh {
  triangles : Array[Triangle]
  nodes : Array[BvhNodeData]
  root : Int
}

fn axis_val(v : Vec3, axis : Int) -> Double {
  if axis == 0 { v.x } else if axis == 1 { v.y } else { v.z }
}

fn build_recursive(
  triangles : Array[Triangle],
  indices : Array[Int],
  start : Int,
  end : Int,
  nodes : Array[BvhNodeData],
) -> Int {
  let count = end - start
  let mut total_bounds = Aabb::empty()
  let mut centroid_bounds = Aabb::empty()
  for i = start; i < end; i = i + 1 {
    let t = triangles[indices[i]]
    total_bounds = total_bounds.merge(t.bounds)
    centroid_bounds = centroid_bounds.expand_point(t.centroid)
  }

  if count <= 4 {
    let leaf_tris : Array[Int] = []
    for i = start; i < end; i = i + 1 {
      leaf_tris.push(indices[i])
    }
    let idx = nodes.length()
    nodes.push({
      bounds: total_bounds,
      is_leaf: true,
      tri_indices: leaf_tris,
      left: -1,
      right: -1,
      hit_next: -1,
      miss_next: -1,
    })
    return idx
  }

  // Binned SAH split (8 buckets across 3 axes)
  let mut best_cost = 1.0e30
  let mut best_axis = 0
  let mut best_split = 0.0
  let parent_area = max_d(1.0e-9, total_bounds.surface_area())

  for axis = 0; axis < 3; axis = axis + 1 {
    let c_min = axis_val(centroid_bounds.min, axis)
    let c_max = axis_val(centroid_bounds.max, axis)
    let span = c_max - c_min
    if span < 1.0e-7 {
      continue
    }
    let num_bins = 8
    let bin_bounds : Array[Aabb] = Array::make(num_bins, Aabb::empty())
    let bin_counts : Array[Int] = Array::make(num_bins, 0)
    for i = start; i < end; i = i + 1 {
      let t = triangles[indices[i]]
      let c = axis_val(t.centroid, axis)
      let mut b = ((c - c_min) / span * num_bins.to_double()).to_int()
      if b >= num_bins { b = num_bins - 1 }
      if b < 0 { b = 0 }
      bin_counts[b] = bin_counts[b] + 1
      bin_bounds[b] = bin_bounds[b].merge(t.bounds)
    }

    for split_bin = 1; split_bin < num_bins; split_bin = split_bin + 1 {
      let mut lb = Aabb::empty()
      let mut lc = 0
      for k = 0; k < split_bin; k = k + 1 {
        if bin_counts[k] > 0 {
          lc = lc + bin_counts[k]
          lb = lb.merge(bin_bounds[k])
        }
      }
      let mut rb = Aabb::empty()
      let mut rc = 0
      for k = split_bin; k < num_bins; k = k + 1 {
        if bin_counts[k] > 0 {
          rc = rc + bin_counts[k]
          rb = rb.merge(bin_bounds[k])
        }
      }
      if lc > 0 && rc > 0 {
        let cost = 1.0 + (lc.to_double() * lb.surface_area() + rc.to_double() * rb.surface_area()) / parent_area
        if cost < best_cost {
          best_cost = cost
          best_axis = axis
          best_split = c_min + span * (split_bin.to_double() / num_bins.to_double())
        }
      }
    }
  }

  let mut mid = start
  if best_cost < 1.0e29 {
    let mut left_i = start
    let mut right_i = end - 1
    while left_i <= right_i {
      let cv = axis_val(triangles[indices[left_i]].centroid, best_axis)
      if cv < best_split {
        left_i = left_i + 1
      } else {
        let tmp = indices[left_i]
        indices[left_i] = indices[right_i]
        indices[right_i] = tmp
        right_i = right_i - 1
      }
    }
    mid = left_i
  }

  if mid == start || mid == end {
    mid = start + count / 2
  }

  let node_idx = nodes.length()
  nodes.push({
    bounds: total_bounds,
    is_leaf: false,
    tri_indices: [],
    left: -1,
    right: -1,
    hit_next: -1,
    miss_next: -1,
  })
  let l_idx = build_recursive(triangles, indices, start, mid, nodes)
  let r_idx = build_recursive(triangles, indices, mid, end, nodes)
  nodes[node_idx].left = l_idx
  nodes[node_idx].right = r_idx
  node_idx
}

fn thread_stackless_links(nodes : Array[BvhNodeData], idx : Int, next_after : Int) -> Unit {
  let n = nodes[idx]
  n.miss_next = next_after
  if n.is_leaf {
    n.hit_next = next_after
  } else {
    n.hit_next = n.left
    thread_stackless_links(nodes, n.left, n.right)
    thread_stackless_links(nodes, n.right, next_after)
  }
}

pub fn StaticMeshBvh::build(triangles : Array[Triangle]) -> StaticMeshBvh {
  let n = triangles.length()
  let indices : Array[Int] = Array::make(n, 0)
  for i = 0; i < n; i = i + 1 {
    indices[i] = i
  }
  let nodes : Array[BvhNodeData] = []
  let root = build_recursive(triangles, indices, 0, n, nodes)
  if root >= 0 {
    thread_stackless_links(nodes, root, -1)
  }
  { triangles, nodes, root }
}

pub struct BvhQueryStats {
  mut aabb_tests : Int
  mut leaf_visits : Int
  mut candidate_tris : Int
}

pub fn BvhQueryStats::new() -> BvhQueryStats {
  { aabb_tests: 0, leaf_visits: 0, candidate_tris: 0 }
}

// Tail-recursive stackless BVH traversal using threaded hit_next / miss_next links
fn query_stackless_tail(
  bvh : StaticMeshBvh,
  node_idx : Int,
  query_box : Aabb,
  out_tris : Array[Int],
  stats : BvhQueryStats,
) -> Unit {
  if node_idx < 0 {
    return
  }
  let node = bvh.nodes[node_idx]
  stats.aabb_tests = stats.aabb_tests + 1
  if node.bounds.overlaps(query_box) {
    if node.is_leaf {
      stats.leaf_visits = stats.leaf_visits + 1
      for i = 0; i < node.tri_indices.length(); i = i + 1 {
        let tid = node.tri_indices[i]
        if bvh.triangles[tid].bounds.overlaps(query_box) {
          out_tris.push(tid)
          stats.candidate_tris = stats.candidate_tris + 1
        }
      }
    }
    query_stackless_tail(bvh, node.hit_next, query_box, out_tris, stats)
  } else {
    query_stackless_tail(bvh, node.miss_next, query_box, out_tris, stats)
  }
}

pub fn StaticMeshBvh::query_aabb(
  self : StaticMeshBvh,
  query_box : Aabb,
  out_tris : Array[Int],
  stats : BvhQueryStats,
) -> Unit {
  query_stackless_tail(self, self.root, query_box, out_tris, stats)
}
