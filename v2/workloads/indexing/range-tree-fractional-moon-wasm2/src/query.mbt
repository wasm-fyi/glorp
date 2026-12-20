// ============================================================================
// O(log N + k) Orthogonal Rectangle Queries via Fractional Cascading
// ============================================================================

priv struct QueryResult {
  count : Int
  xor_hash : UInt64
  weight_sum : UInt64
  nodes_visited : Int
}

fn walk_range_cascaded(
  node : RangeNode,
  pts_by_id : Array[Point2D],
  x1 : Int,
  x2 : Int,
  y1 : Int,
  y2 : Int,
  y_idx : Int,
  acc : FixedArray[UInt64], // [0]=count, [1]=xor_hash, [2]=weight_sum, [3]=nodes_visited
) -> Unit {
  acc[3] = acc[3] + 1UL
  let ys = node_y_array(node)
  let n = ys.length()
  if y_idx < 0 || y_idx >= n || ys[y_idx].y > y2 {
    return
  }

  let mn_x = node_min_x(node)
  let mx_x = node_max_x(node)
  if mx_x < x1 || mn_x > x2 {
    return
  }

  if x1 <= mn_x && mx_x <= x2 {
    // Canonical subtree completely contained in X-range: report all y in [y1, y2] in O(1 + k_u)!
    let mut i = y_idx
    while i < n && ys[i].y <= y2 {
      let pid = ys[i].pt_idx
      acc[0] = acc[0] + 1UL
      acc[1] = acc[1] ^ ((pid.to_uint64() + 1UL) * 0x9e3779b97f4a7c15UL)
      acc[2] = acc[2] + pts_by_id[pid].weight
      i = i + 1
    }
    return
  }

  match node {
    Leaf(_, _, leaf_ys) => {
      let mut i = y_idx
      while i < leaf_ys.length() && leaf_ys[i].y <= y2 {
        let pt = pts_by_id[leaf_ys[i].pt_idx]
        if pt.x >= x1 && pt.x <= x2 {
          acc[0] = acc[0] + 1UL
          acc[1] = acc[1] ^ ((pt.id.to_uint64() + 1UL) * 0x9e3779b97f4a7c15UL)
          acc[2] = acc[2] + pt.weight
        }
        i = i + 1
      }
    }
    Internal(_, _, cur_ys, left, right) => {
      let next_l = cur_ys[y_idx].left_ptr
      let next_r = cur_ys[y_idx].right_ptr
      walk_range_cascaded(left, pts_by_id, x1, x2, y1, y2, next_l, acc)
      walk_range_cascaded(right, pts_by_id, x1, x2, y1, y2, next_r, acc)
    }
  }
}

fn query_rect(
  root : RangeNode,
  pts_by_id : Array[Point2D],
  x1 : Int,
  x2 : Int,
  y1 : Int,
  y2 : Int,
) -> QueryResult raise RangeQueryError {
  if x1 > x2 || y1 > y2 {
    raise InvalidBounds(x1, x2, y1, y2)
  }
  let root_ys = node_y_array(root)
  // Single binary search at the root! All recursive steps use O(1) cascade pointers.
  let y_idx = lower_bound_y(root_ys, y1)
  let acc = FixedArray::make(4, 0UL)
  walk_range_cascaded(root, pts_by_id, x1, x2, y1, y2, y_idx, acc)
  QueryResult::{
    count: acc[0].to_int(),
    xor_hash: acc[1],
    weight_sum: acc[2],
    nodes_visited: acc[3].to_int(),
  }
}

fn brute_force_rect(
  pts : Array[Point2D],
  x1 : Int,
  x2 : Int,
  y1 : Int,
  y2 : Int,
) -> (Int, UInt64, UInt64) {
  let mut cnt = 0
  let mut xh = 0UL
  let mut wsum = 0UL
  for i = 0; i < pts.length(); i = i + 1 {
    let p = pts[i]
    if p.x >= x1 && p.x <= x2 && p.y >= y1 && p.y <= y2 {
      cnt = cnt + 1
      xh = xh ^ ((p.id.to_uint64() + 1UL) * 0x9e3779b97f4a7c15UL)
      wsum = wsum + p.weight
    }
  }
  (cnt, xh, wsum)
}
