// Flat left-balanced array KD-tree (Jensen 2003 layout: children at 2*i, 2*i+1)
// with quickselect median splitting, bounded priority max-heap k-queue,
// and incremental axis-aligned bounding-box branch pruning.

pub struct FlatKdTree {
  dim : Int
  count : Int
  // 1-indexed flat node storage (size (count + 1) * dim and count + 1)
  tree_pts : FixedArray[Double]
  tree_ids : FixedArray[Int]
  tree_axes : FixedArray[Int]
}

// Exact size of left subtree in a left-balanced binary tree of n nodes
fn left_subtree_size(n : Int) -> Int {
  if n <= 1 {
    return 0
  }
  let mut m = 1
  while m * 2 - 1 <= n {
    m = m * 2
  }
  let rem = n - (m - 1)
  let half = m / 2
  let left_bottom = if rem < half { rem } else { half }
  (half - 1) + left_bottom
}

fn coord_at(pts : FixedArray[Double], dim : Int, idx : Int, axis : Int) -> Double {
  pts[idx * dim + axis]
}

fn select_kth(
  pts : FixedArray[Double],
  dim : Int,
  perm : FixedArray[Int],
  lo_in : Int,
  hi_in : Int,
  k : Int,
  axis : Int,
) -> Unit {
  let mut lo = lo_in
  let mut hi = hi_in - 1
  while lo < hi {
    let mid = lo + ((hi - lo) >> 1)
    let a = coord_at(pts, dim, perm[lo], axis)
    let b = coord_at(pts, dim, perm[mid], axis)
    let c = coord_at(pts, dim, perm[hi], axis)
    let pivot_pos = if (a <= b && b <= c) || (c <= b && b <= a) {
      mid
    } else if (b <= a && a <= c) || (c <= a && a <= b) {
      lo
    } else {
      hi
    }
    let pv_id = perm[pivot_pos]
    perm[pivot_pos] = perm[hi]
    perm[hi] = pv_id
    let pivot_val = coord_at(pts, dim, pv_id, axis)

    let mut store = lo
    for i = lo; i < hi; i = i + 1 {
      let id_i = perm[i]
      if coord_at(pts, dim, id_i, axis) < pivot_val {
        perm[i] = perm[store]
        perm[store] = id_i
        store = store + 1
      }
    }
    perm[hi] = perm[store]
    perm[store] = pv_id

    if store == k {
      return
    } else if store < k {
      lo = store + 1
    } else {
      hi = store - 1
    }
  }
}

fn choose_split_axis(
  pts : FixedArray[Double],
  dim : Int,
  perm : FixedArray[Int],
  lo : Int,
  hi : Int,
) -> Int {
  let mut best_axis = 0
  let mut best_span = -1.0
  for d = 0; d < dim; d = d + 1 {
    let mut mn = 1.0e30
    let mut mx = -1.0e30
    for i = lo; i < hi; i = i + 1 {
      let v = coord_at(pts, dim, perm[i], d)
      if v < mn {
        mn = v
      }
      if v > mx {
        mx = v
      }
    }
    let span = mx - mn
    if span > best_span {
      best_span = span
      best_axis = d
    }
  }
  best_axis
}

fn build_rec(
  pts : FixedArray[Double],
  dim : Int,
  perm : FixedArray[Int],
  tree_pts : FixedArray[Double],
  tree_ids : FixedArray[Int],
  tree_axes : FixedArray[Int],
  node : Int,
  lo : Int,
  hi : Int,
) -> Unit {
  let n = hi - lo
  if n <= 0 {
    return
  }
  let axis = choose_split_axis(pts, dim, perm, lo, hi)
  let left_n = left_subtree_size(n)
  let mid = lo + left_n
  if n > 1 {
    select_kth(pts, dim, perm, lo, hi, mid, axis)
  }

  let pid = perm[mid]
  tree_ids[node] = pid
  tree_axes[node] = axis
  for d = 0; d < dim; d = d + 1 {
    tree_pts[node * dim + d] = pts[pid * dim + d]
  }

  if mid > lo {
    build_rec(pts, dim, perm, tree_pts, tree_ids, tree_axes, node * 2, lo, mid)
  }
  if mid + 1 < hi {
    build_rec(
      pts,
      dim,
      perm,
      tree_pts,
      tree_ids,
      tree_axes,
      node * 2 + 1,
      mid + 1,
      hi,
    )
  }
}

pub fn FlatKdTree::build(
  pts : FixedArray[Double],
  dim : Int,
  count : Int,
) -> FlatKdTree {
  let tree_pts = FixedArray::make((count + 1) * dim, 0.0)
  let tree_ids = FixedArray::make(count + 1, -1)
  let tree_axes = FixedArray::make(count + 1, 0)
  let perm = FixedArray::make(count, 0)
  for i = 0; i < count; i = i + 1 {
    perm[i] = i
  }
  if count > 0 {
    build_rec(pts, dim, perm, tree_pts, tree_ids, tree_axes, 1, 0, count)
  }
  { dim, count, tree_pts, tree_ids, tree_axes }
}

pub struct KnnMaxHeap {
  cap : Int
  mut size : Int
  dists : FixedArray[Double]
  ids : FixedArray[Int]
}

pub fn KnnMaxHeap::new(k : Int) -> KnnMaxHeap {
  {
    cap: k,
    size: 0,
    dists: FixedArray::make(k, 1.0e30),
    ids: FixedArray::make(k, -1),
  }
}

pub fn KnnMaxHeap::reset(self : KnnMaxHeap) -> Unit {
  self.size = 0
}

fn KnnMaxHeap::max_dist2(self : KnnMaxHeap) -> Double {
  if self.size < self.cap {
    1.0e30
  } else {
    self.dists[0]
  }
}

fn KnnMaxHeap::push(self : KnnMaxHeap, dist2 : Double, id : Int) -> Unit {
  if self.size < self.cap {
    let mut idx = self.size
    self.size = self.size + 1
    while idx > 0 {
      let parent = (idx - 1) >> 1
      if dist2 > self.dists[parent] {
        self.dists[idx] = self.dists[parent]
        self.ids[idx] = self.ids[parent]
        idx = parent
      } else {
        break
      }
    }
    self.dists[idx] = dist2
    self.ids[idx] = id
  } else if dist2 < self.dists[0] {
    let mut idx = 0
    let half = self.size >> 1
    while idx < half {
      let left = (idx << 1) + 1
      let right = left + 1
      let mut best = left
      if right < self.size && self.dists[right] > self.dists[left] {
        best = right
      }
      if self.dists[best] > dist2 {
        self.dists[idx] = self.dists[best]
        self.ids[idx] = self.ids[best]
        idx = best
      } else {
        break
      }
    }
    self.dists[idx] = dist2
    self.ids[idx] = id
  }
}

// Sort max-heap contents in-place into ascending distance order
pub fn KnnMaxHeap::sort_ascending(self : KnnMaxHeap) -> Unit {
  let n = self.size
  for i = 0; i < n; i = i + 1 {
    let mut min_j = i
    for j = i + 1; j < n; j = j + 1 {
      if self.dists[j] < self.dists[min_j] ||
        (self.dists[j] == self.dists[min_j] && self.ids[j] < self.ids[min_j]) {
        min_j = j
      }
    }
    if min_j != i {
      let td = self.dists[i]
      self.dists[i] = self.dists[min_j]
      self.dists[min_j] = td
      let ti = self.ids[i]
      self.ids[i] = self.ids[min_j]
      self.ids[min_j] = ti
    }
  }
}

fn knn_rec(
  tree : FlatKdTree,
  node : Int,
  query : FixedArray[Double],
  box_off : FixedArray[Double],
  box_d2 : Double,
  heap : KnnMaxHeap,
) -> Unit {
  if node > tree.count {
    return
  }
  if box_d2 >= heap.max_dist2() {
    return
  }

  let dim = tree.dim
  let base = node * dim
  let mut d2 = 0.0
  for d = 0; d < dim; d = d + 1 {
    let diff = query[d] - tree.tree_pts[base + d]
    d2 = d2 + diff * diff
  }
  heap.push(d2, tree.tree_ids[node])

  let axis = tree.tree_axes[node]
  let split_val = tree.tree_pts[base + axis]
  let delta = query[axis] - split_val

  let near_child = if delta <= 0.0 { node * 2 } else { node * 2 + 1 }
  let far_child = if delta <= 0.0 { node * 2 + 1 } else { node * 2 }

  if near_child <= tree.count {
    knn_rec(tree, near_child, query, box_off, box_d2, heap)
  }

  if far_child <= tree.count {
    let old_off = box_off[axis]
    let abs_delta = delta.abs()
    let next_off = if abs_delta > old_off { abs_delta } else { old_off }
    let next_box_d2 = box_d2 - old_off * old_off + next_off * next_off
    if next_box_d2 < heap.max_dist2() {
      box_off[axis] = next_off
      knn_rec(tree, far_child, query, box_off, next_box_d2, heap)
      box_off[axis] = old_off
    }
  }
}

pub fn FlatKdTree::knn_search(
  self : FlatKdTree,
  query : FixedArray[Double],
  heap : KnnMaxHeap,
) -> Unit {
  heap.reset()
  if self.count == 0 || heap.cap <= 0 {
    return
  }
  let box_off = FixedArray::make(self.dim, 0.0)
  knn_rec(self, 1, query, box_off, 0.0, heap)
  heap.sort_ascending()
}

fn radius_rec(
  tree : FlatKdTree,
  node : Int,
  query : FixedArray[Double],
  box_off : FixedArray[Double],
  box_d2 : Double,
  r2 : Double,
) -> (Int, Double) {
  if node > tree.count || box_d2 > r2 {
    return (0, 0.0)
  }
  let dim = tree.dim
  let base = node * dim
  let mut d2 = 0.0
  for d = 0; d < dim; d = d + 1 {
    let diff = query[d] - tree.tree_pts[base + d]
    d2 = d2 + diff * diff
  }
  let mut cnt = if d2 <= r2 { 1 } else { 0 }
  let mut sum_d2 = if d2 <= r2 { d2 } else { 0.0 }

  let axis = tree.tree_axes[node]
  let delta = query[axis] - tree.tree_pts[base + axis]
  let near_child = if delta <= 0.0 { node * 2 } else { node * 2 + 1 }
  let far_child = if delta <= 0.0 { node * 2 + 1 } else { node * 2 }

  if near_child <= tree.count {
    let (c1, s1) = radius_rec(tree, near_child, query, box_off, box_d2, r2)
    cnt = cnt + c1
    sum_d2 = sum_d2 + s1
  }

  if far_child <= tree.count {
    let old_off = box_off[axis]
    let abs_delta = delta.abs()
    let next_off = if abs_delta > old_off { abs_delta } else { old_off }
    let next_box_d2 = box_d2 - old_off * old_off + next_off * next_off
    if next_box_d2 <= r2 {
      box_off[axis] = next_off
      let (c2, s2) = radius_rec(tree, far_child, query, box_off, next_box_d2, r2)
      cnt = cnt + c2
      sum_d2 = sum_d2 + s2
      box_off[axis] = old_off
    }
  }
  (cnt, sum_d2)
}

pub fn FlatKdTree::radius_count_sum(
  self : FlatKdTree,
  query : FixedArray[Double],
  r2 : Double,
) -> (Int, Double) {
  if self.count == 0 {
    return (0, 0.0)
  }
  let box_off = FixedArray::make(self.dim, 0.0)
  radius_rec(self, 1, query, box_off, 0.0, r2)
}
