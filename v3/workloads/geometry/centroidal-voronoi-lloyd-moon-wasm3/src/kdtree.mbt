pub struct Site {
  mut x : Double
  mut y : Double
  id : Int
}

priv struct KdNode {
  site_idx : Int
  axis : Int // 0 = x, 1 = y
  split_val : Double
  min_x : Double
  max_x : Double
  min_y : Double
  max_y : Double
  left : Int
  right : Int
}

pub struct KdTree2D {
  priv nodes : Array[KdNode]
  priv root : Int
}

fn insertion_sort_range(order : Array[Int], sites : Array[Site], lo : Int, hi : Int, axis : Int) -> Unit {
  for i = lo + 1; i <= hi; i = i + 1 {
    let key = order[i]
    let kv = if axis == 0 { sites[key].x } else { sites[key].y }
    let mut j = i - 1
    while j >= lo {
      let jv = if axis == 0 { sites[order[j]].x } else { sites[order[j]].y }
      if jv > kv {
        order[j + 1] = order[j]
        j = j - 1
      } else {
        break
      }
    }
    order[j + 1] = key
  }
}

fn quickselect_range(order : Array[Int], sites : Array[Site], lo : Int, hi : Int, k : Int, axis : Int) -> Unit {
  let mut l = lo
  let mut r = hi
  while r - l > 12 {
    let mid = (l + r) >> 1
    let pivot_idx = order[mid]
    let pivot_val = if axis == 0 { sites[pivot_idx].x } else { sites[pivot_idx].y }
    order[mid] = order[r]
    order[r] = pivot_idx

    let mut store = l
    for i = l; i < r; i = i + 1 {
      let oi = order[i]
      let v = if axis == 0 { sites[oi].x } else { sites[oi].y }
      if v < pivot_val {
        let tmp = order[store]
        order[store] = oi
        order[i] = tmp
        store = store + 1
      }
    }
    order[r] = order[store]
    order[store] = pivot_idx

    if store == k {
      return
    } else if store < k {
      l = store + 1
    } else {
      r = store - 1
    }
  }
  insertion_sort_range(order, sites, l, r, axis)
}

fn build_kd_rec(
  nodes : Array[KdNode],
  order : Array[Int],
  sites : Array[Site],
  lo : Int,
  hi : Int,
  depth : Int
) -> Int {
  if lo > hi {
    return -1
  }
  let axis = depth & 1
  let mid = (lo + hi) >> 1
  if lo < hi {
    quickselect_range(order, sites, lo, hi, mid, axis)
  }

  let s_idx = order[mid]
  let split_val = if axis == 0 { sites[s_idx].x } else { sites[s_idx].y }

  let mut min_x = sites[s_idx].x
  let mut max_x = min_x
  let mut min_y = sites[s_idx].y
  let mut max_y = min_y
  for i = lo; i <= hi; i = i + 1 {
    let p = sites[order[i]]
    if p.x < min_x { min_x = p.x }
    if p.x > max_x { max_x = p.x }
    if p.y < min_y { min_y = p.y }
    if p.y > max_y { max_y = p.y }
  }

  let left = build_kd_rec(nodes, order, sites, lo, mid - 1, depth + 1)
  let right = build_kd_rec(nodes, order, sites, mid + 1, hi, depth + 1)

  let node_id = nodes.length()
  nodes.push({
    site_idx: s_idx,
    axis,
    split_val,
    min_x,
    max_x,
    min_y,
    max_y,
    left,
    right,
  })
  node_id
}

pub fn KdTree2D::build(sites : Array[Site]) -> KdTree2D {
  let n = sites.length()
  let order : Array[Int] = Array::make(n, 0)
  for i = 0; i < n; i = i + 1 {
    order[i] = i
  }
  let nodes : Array[KdNode] = []
  let root = build_kd_rec(nodes, order, sites, 0, n - 1, 0)
  { nodes, root }
}

fn box_dist_sq(node : KdNode, qx : Double, qy : Double) -> Double {
  let dx = if qx < node.min_x {
    node.min_x - qx
  } else if qx > node.max_x {
    qx - node.max_x
  } else {
    0.0
  }
  let dy = if qy < node.min_y {
    node.min_y - qy
  } else if qy > node.max_y {
    qy - node.max_y
  } else {
    0.0
  }
  dx * dx + dy * dy
}

pub struct NeighborCand {
  site_idx : Int
  dist_sq : Double
}

fn collect_radius_rec(
  tree : KdTree2D,
  sites : Array[Site],
  node_id : Int,
  qx : Double,
  qy : Double,
  exclude_idx : Int,
  radius_sq : Double,
  out : Array[NeighborCand]
) -> Unit {
  if node_id < 0 {
    return
  }
  let node = tree.nodes[node_id]
  if box_dist_sq(node, qx, qy) > radius_sq {
    return
  }

  let si = node.site_idx
  if si != exclude_idx {
    let dx = sites[si].x - qx
    let dy = sites[si].y - qy
    let d2 = dx * dx + dy * dy
    if d2 <= radius_sq {
      out.push({ site_idx: si, dist_sq: d2 })
    }
  }

  let qv = if node.axis == 0 { qx } else { qy }
  if qv <= node.split_val {
    collect_radius_rec(tree, sites, node.left, qx, qy, exclude_idx, radius_sq, out)
    collect_radius_rec(tree, sites, node.right, qx, qy, exclude_idx, radius_sq, out)
  } else {
    collect_radius_rec(tree, sites, node.right, qx, qy, exclude_idx, radius_sq, out)
    collect_radius_rec(tree, sites, node.left, qx, qy, exclude_idx, radius_sq, out)
  }
}

/// Returns candidate neighbor sites within radius_sq, sorted by ascending squared distance.
pub fn KdTree2D::query_radius_sorted(
  self : KdTree2D,
  sites : Array[Site],
  site_idx : Int,
  radius_sq : Double
) -> Array[NeighborCand] {
  let out : Array[NeighborCand] = []
  let p = sites[site_idx]
  collect_radius_rec(self, sites, self.root, p.x, p.y, site_idx, radius_sq, out)

  // Insertion sort candidates by distance (ascending) for security-radius early exit
  let n = out.length()
  for i = 1; i < n; i = i + 1 {
    let key = out[i]
    let mut j = i - 1
    while j >= 0 && out[j].dist_sq > key.dist_sq {
      out[j + 1] = out[j]
      j = j - 1
    }
    out[j + 1] = key
  }
  out
}

fn nn_rec(
  tree : KdTree2D,
  sites : Array[Site],
  node_id : Int,
  qx : Double,
  qy : Double,
  exclude_idx : Int,
  best_sq : Double
) -> Double {
  if node_id < 0 {
    return best_sq
  }
  let node = tree.nodes[node_id]
  if box_dist_sq(node, qx, qy) >= best_sq {
    return best_sq
  }
  let mut cur_best = best_sq
  let si = node.site_idx
  if si != exclude_idx {
    let dx = sites[si].x - qx
    let dy = sites[si].y - qy
    let d2 = dx * dx + dy * dy
    if d2 < cur_best {
      cur_best = d2
    }
  }
  let qv = if node.axis == 0 { qx } else { qy }
  if qv <= node.split_val {
    cur_best = nn_rec(tree, sites, node.left, qx, qy, exclude_idx, cur_best)
    cur_best = nn_rec(tree, sites, node.right, qx, qy, exclude_idx, cur_best)
  } else {
    cur_best = nn_rec(tree, sites, node.right, qx, qy, exclude_idx, cur_best)
    cur_best = nn_rec(tree, sites, node.left, qx, qy, exclude_idx, cur_best)
  }
  cur_best
}

pub fn KdTree2D::nearest_other_dist_sq(self : KdTree2D, sites : Array[Site], site_idx : Int) -> Double {
  let p = sites[site_idx]
  nn_rec(self, sites, self.root, p.x, p.y, site_idx, 1.0e30)
}
