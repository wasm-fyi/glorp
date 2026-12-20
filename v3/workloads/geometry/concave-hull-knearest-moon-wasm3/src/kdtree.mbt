pub struct KDNode {
  pt_idx : Int
  split_dim : Int // 0 = x, 1 = y
  left : Int
  right : Int
}

pub struct KDTree {
  pts : Array[Point]
  nodes : Array[KDNode]
  root : Int
}

fn build_kd_rec(
  pts : Array[Point],
  indices : Array[Int],
  lo : Int,
  hi : Int,
  depth : Int,
  nodes : Array[KDNode]
) -> Int {
  if lo >= hi {
    return -1
  }
  let dim = depth & 1
  // Slice sort on [lo, hi) for median split
  let sub : Array[Int] = Array(capacity=hi - lo)
  for i = lo; i < hi; i = i + 1 {
    sub.push(indices[i])
  }
  sub.sort_by(fn(ia, ib) {
    let va = if dim == 0 { pts[ia].x } else { pts[ia].y }
    let vb = if dim == 0 { pts[ib].x } else { pts[ib].y }
    if va < vb {
      -1
    } else if va > vb {
      1
    } else {
      0
    }
  })
  for i = 0; i < sub.length(); i = i + 1 {
    indices[lo + i] = sub[i]
  }
  let mid = (lo + hi) / 2
  let node_idx = nodes.length()
  nodes.push({ pt_idx: indices[mid], split_dim: dim, left: -1, right: -1 })
  let left_id = build_kd_rec(pts, indices, lo, mid, depth + 1, nodes)
  let right_id = build_kd_rec(pts, indices, mid + 1, hi, depth + 1, nodes)
  nodes[node_idx] = {
    pt_idx: indices[mid],
    split_dim: dim,
    left: left_id,
    right: right_id,
  }
  node_idx
}

pub fn build_kd_tree(pts : Array[Point]) -> KDTree {
  let n = pts.length()
  let indices : Array[Int] = Array(capacity=n)
  for i = 0; i < n; i = i + 1 {
    indices.push(i)
  }
  let nodes : Array[KDNode] = Array(capacity=n)
  let root = build_kd_rec(pts, indices, 0, n, 0, nodes)
  { pts, nodes, root }
}

struct Neighbor {
  idx : Int
  d2 : Double
}

fn kd_knn_rec(
  tree : KDTree,
  node_id : Int,
  q : Point,
  k : Int,
  used : Array[Bool],
  allow_idx : Int,
  best : Array[Neighbor]
) -> Unit {
  if node_id < 0 {
    return
  }
  let node = tree.nodes[node_id]
  let pid = node.pt_idx
  let p = tree.pts[pid]

  if !used[pid] || pid == allow_idx {
    let d2 = dist2(q, p)
    if d2 > 1.0e-18 {
      if best.length() < k || d2 < best[best.length() - 1].d2 {
        best.push({ idx: pid, d2 })
        // Insertion bubble to keep `best` sorted ascending by d2
        let mut j = best.length() - 1
        while j > 0 && best[j].d2 < best[j - 1].d2 {
          let tmp = best[j - 1]
          best[j - 1] = best[j]
          best[j] = tmp
          j = j - 1
        }
        if best.length() > k {
          ignore(best.pop())
        }
      }
    }
  }

  let diff = if node.split_dim == 0 { q.x - p.x } else { q.y - p.y }
  let first = if diff <= 0.0 { node.left } else { node.right }
  let second = if diff <= 0.0 { node.right } else { node.left }

  kd_knn_rec(tree, first, q, k, used, allow_idx, best)
  let worst_d2 = if best.length() < k {
    1.0e300
  } else {
    best[best.length() - 1].d2
  }
  if diff * diff <= worst_d2 {
    kd_knn_rec(tree, second, q, k, used, allow_idx, best)
  }
}

pub fn kd_k_nearest(
  tree : KDTree,
  q_idx : Int,
  k : Int,
  used : Array[Bool],
  allow_idx : Int
) -> Array[Int] {
  let best : Array[Neighbor] = Array(capacity=k + 1)
  kd_knn_rec(tree, tree.root, tree.pts[q_idx], k, used, allow_idx, best)
  let out : Array[Int] = Array(capacity=best.length())
  for i = 0; i < best.length(); i = i + 1 {
    out.push(best[i].idx)
  }
  out
}
