// ============================================================================
// Balanced X-BST Construction with Chazelle Fractional Cascading Merge
// ============================================================================

fn sort_points_by_x(pts : Array[Point2D]) -> Array[Point2D] {
  let arr : Array[Point2D] = []
  for i = 0; i < pts.length(); i = i + 1 {
    arr.push(pts[i])
  }
  arr.sort_by(fn(a, b) {
    if a.x != b.x {
      a.x.compare(b.x)
    } else if a.y != b.y {
      a.y.compare(b.y)
    } else {
      a.id.compare(b.id)
    }
  })
  arr
}

fn node_y_array(node : RangeNode) -> FixedArray[CascadeEntry] {
  match node {
    Leaf(_, _, ys) => ys
    Internal(_, _, ys, _, _) => ys
  }
}

fn node_min_x(node : RangeNode) -> Int {
  match node {
    Leaf(mn, _, _) => mn
    Internal(mn, _, _, _, _) => mn
  }
}

fn node_max_x(node : RangeNode) -> Int {
  match node {
    Leaf(_, mx, _) => mx
    Internal(_, mx, _, _, _) => mx
  }
}

fn merge_with_cascade(
  left_ys : FixedArray[CascadeEntry],
  right_ys : FixedArray[CascadeEntry],
) -> FixedArray[CascadeEntry] {
  let n_l = left_ys.length()
  let n_r = right_ys.length()
  let total = n_l + n_r
  let placeholder = CascadeEntry::{ y: 0, pt_idx: -1, left_ptr: 0, right_ptr: 0 }
  let merged = FixedArray::make(total, placeholder)

  let mut i = 0
  let mut j = 0
  let mut k = 0
  let mut lp = 0
  let mut rp = 0

  while i < n_l || j < n_r {
    let take_left = if j >= n_r {
      true
    } else if i >= n_l {
      false
    } else {
      left_ys[i].y <= right_ys[j].y
    }

    let src = if take_left {
      let e = left_ys[i]
      i = i + 1
      e
    } else {
      let e = right_ys[j]
      j = j + 1
      e
    }

    while lp < n_l && left_ys[lp].y < src.y {
      lp = lp + 1
    }
    while rp < n_r && right_ys[rp].y < src.y {
      rp = rp + 1
    }

    merged[k] = CascadeEntry::{
      y: src.y,
      pt_idx: src.pt_idx,
      left_ptr: lp,
      right_ptr: rp,
    }
    k = k + 1
  }

  merged
}

fn build_node(
  sorted_pts : Array[Point2D],
  lo : Int,
  hi : Int,
  node_count_ref : FixedArray[Int],
  cascade_links_ref : FixedArray[Int],
) -> RangeNode {
  node_count_ref[0] = node_count_ref[0] + 1
  let count = hi - lo
  if count <= 1 {
    let p = sorted_pts[lo]
    let ys = FixedArray::make(1, CascadeEntry::{
      y: p.y,
      pt_idx: p.id,
      left_ptr: -1,
      right_ptr: -1,
    })
    return Leaf(p.x, p.x, ys)
  }

  let mid = lo + (count >> 1)
  let left = build_node(sorted_pts, lo, mid, node_count_ref, cascade_links_ref)
  let right = build_node(sorted_pts, mid, hi, node_count_ref, cascade_links_ref)

  let left_ys = node_y_array(left)
  let right_ys = node_y_array(right)
  let merged = merge_with_cascade(left_ys, right_ys)
  cascade_links_ref[0] = cascade_links_ref[0] + merged.length()

  let min_x = node_min_x(left)
  let max_x = node_max_x(right)
  Internal(min_x, max_x, merged, left, right)
}

fn lower_bound_y(ys : FixedArray[CascadeEntry], target_y : Int) -> Int {
  let mut lo = 0
  let mut hi = ys.length()
  while lo < hi {
    let mid = lo + ((hi - lo) >> 1)
    if ys[mid].y < target_y {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  lo
}
