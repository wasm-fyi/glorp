// ============================================================================
// CART Classification & Regression Trainer with Pre-Sorted Feature Index Lists
// ============================================================================

priv enum TreeTask {
  Classification
  Regression
}

priv struct CartNode {
  mut is_leaf : Bool
  feature : Int
  threshold : Double
  mut left : Int
  mut right : Int
  pred_class : Int
  pred_value : Double
  n_samples : Int
  node_risk : Double
}

priv struct CartTree {
  task : TreeTask
  n_train : Int
  nodes : Array[CartNode]
  root : Int
}

fn sort_indices_by_feature(
  indices : Array[Int],
  x : Array[Array[Double]],
  feat : Int,
) -> Array[Int] {
  let arr = Array::makei(indices.length(), fn(i) { indices[i] })
  let n = arr.length()
  if n <= 1 {
    return arr
  }
  let tmp = Array::make(n, 0)

  fn merge_sort(lo : Int, hi : Int) -> Unit {
    if hi - lo <= 1 {
      return
    }
    let mid = (lo + hi) / 2
    merge_sort(lo, mid)
    merge_sort(mid, hi)
    let mut i = lo
    let mut j = mid
    let mut k = lo
    while i < mid && j < hi {
      if x[arr[i]][feat] <= x[arr[j]][feat] {
        tmp[k] = arr[i]
        i = i + 1
      } else {
        tmp[k] = arr[j]
        j = j + 1
      }
      k = k + 1
    }
    while i < mid {
      tmp[k] = arr[i]
      i = i + 1
      k = k + 1
    }
    while j < hi {
      tmp[k] = arr[j]
      j = j + 1
      k = k + 1
    }
    for p = lo; p < hi; p = p + 1 {
      arr[p] = tmp[p]
    }
  }

  merge_sort(0, n)
  arr
}

fn partition_sorted_lists(
  sorted_lists : Array[Array[Int]],
  x : Array[Array[Double]],
  best_feat : Int,
  thresh : Double,
  n_total_samples : Int,
) -> (Array[Array[Int]], Array[Array[Int]]) {
  let go_left = Array::make(n_total_samples, false)
  let ref_list = sorted_lists[best_feat]
  for i = 0; i < ref_list.length(); i = i + 1 {
    let idx = ref_list[i]
    go_left[idx] = x[idx][best_feat] <= thresh
  }
  let nf = sorted_lists.length()
  let left_lists : Array[Array[Int]] = Array::makei(nf, fn(_) { [] })
  let right_lists : Array[Array[Int]] = Array::makei(nf, fn(_) { [] })
  for f = 0; f < nf; f = f + 1 {
    let src = sorted_lists[f]
    let ll = left_lists[f]
    let rl = right_lists[f]
    for i = 0; i < src.length(); i = i + 1 {
      let idx = src[i]
      if go_left[idx] {
        ll.push(idx)
      } else {
        rl.push(idx)
      }
    }
  }
  (left_lists, right_lists)
}

fn gini_from_counts(counts : Array[Int], total : Int) -> Double {
  if total <= 0 {
    return 0.0
  }
  let inv = 1.0 / total.to_double()
  let mut sum_sq = 0.0
  for c = 0; c < counts.length(); c = c + 1 {
    let p = counts[c].to_double() * inv
    sum_sq = sum_sq + p * p
  }
  1.0 - sum_sq
}

fn fit_cart_classification(
  ds : ClsDataset,
  max_depth : Int,
  min_samples_split : Int,
  min_samples_leaf : Int,
) -> CartTree {
  let nodes : Array[CartNode] = []
  let root_indices = Array::makei(ds.n_train, fn(i) { i })
  let root_sorted : Array[Array[Int]] = Array::makei(ds.n_features, fn(f) {
    sort_indices_by_feature(root_indices, ds.x, f)
  })
  let n_total = ds.n_train.to_double()

  fn build(sorted_lists : Array[Array[Int]], depth : Int) -> Int {
    let sample_list = sorted_lists[0]
    let n = sample_list.length()
    let counts = Array::make(ds.n_classes, 0)
    for i = 0; i < n; i = i + 1 {
      counts[ds.y[sample_list[i]]] += 1
    }
    let mut best_cls = 0
    let mut best_cnt = counts[0]
    for c = 1; c < ds.n_classes; c = c + 1 {
      if counts[c] > best_cnt {
        best_cnt = counts[c]
        best_cls = c
      }
    }
    let node_risk = (n - best_cnt).to_double() / n_total
    let parent_gini = gini_from_counts(counts, n)

    if depth >= max_depth ||
      n < min_samples_split ||
      parent_gini <= 1.0e-12 {
      let id = nodes.length()
      nodes.push({
        is_leaf: true,
        feature: -1,
        threshold: 0.0,
        left: -1,
        right: -1,
        pred_class: best_cls,
        pred_value: best_cls.to_double(),
        n_samples: n,
        node_risk,
      })
      return id
    }

    let mut best_gain = 1.0e-12
    let mut best_feat = -1
    let mut best_thresh = 0.0

    for f = 0; f < ds.n_features; f = f + 1 {
      let sl = sorted_lists[f]
      let left_c = Array::make(ds.n_classes, 0)
      let right_c = Array::makei(ds.n_classes, fn(c) { counts[c] })
      for i = 0; i < n - 1; i = i + 1 {
        let idx = sl[i]
        let cls = ds.y[idx]
        left_c[cls] += 1
        right_c[cls] -= 1
        let n_left = i + 1
        let n_right = n - n_left
        let v_cur = ds.x[idx][f]
        let v_nxt = ds.x[sl[i + 1]][f]
        if v_nxt - v_cur <= 1.0e-12 {
          continue
        }
        if n_left < min_samples_leaf || n_right < min_samples_leaf {
          continue
        }
        let g_left = gini_from_counts(left_c, n_left)
        let g_right = gini_from_counts(right_c, n_right)
        let weighted = (n_left.to_double() * g_left +
          n_right.to_double() * g_right) /
          n.to_double()
        let gain = parent_gini - weighted
        if gain > best_gain {
          best_gain = gain
          best_feat = f
          best_thresh = 0.5 * (v_cur + v_nxt)
        }
      }
    }

    if best_feat == -1 {
      let id = nodes.length()
      nodes.push({
        is_leaf: true,
        feature: -1,
        threshold: 0.0,
        left: -1,
        right: -1,
        pred_class: best_cls,
        pred_value: best_cls.to_double(),
        n_samples: n,
        node_risk,
      })
      return id
    }

    let (l_lists, r_lists) = partition_sorted_lists(
      sorted_lists,
      ds.x,
      best_feat,
      best_thresh,
      ds.n_train,
    )
    let id = nodes.length()
    nodes.push({
      is_leaf: false,
      feature: best_feat,
      threshold: best_thresh,
      left: -1,
      right: -1,
      pred_class: best_cls,
      pred_value: best_cls.to_double(),
      n_samples: n,
      node_risk,
    })
    let lid = build(l_lists, depth + 1)
    let rid = build(r_lists, depth + 1)
    nodes[id].left = lid
    nodes[id].right = rid
    id
  }

  let root = build(root_sorted, 0)
  { task: Classification, n_train: ds.n_train, nodes, root }
}

fn fit_cart_regression(
  ds : RegDataset,
  max_depth : Int,
  min_samples_split : Int,
  min_samples_leaf : Int,
) -> CartTree {
  let nodes : Array[CartNode] = []
  let root_indices = Array::makei(ds.n_train, fn(i) { i })
  let root_sorted : Array[Array[Int]] = Array::makei(ds.n_features, fn(f) {
    sort_indices_by_feature(root_indices, ds.x, f)
  })
  let n_total = ds.n_train.to_double()

  fn build(sorted_lists : Array[Array[Int]], depth : Int) -> Int {
    let sample_list = sorted_lists[0]
    let n = sample_list.length()
    let mut sum_y = 0.0
    for i = 0; i < n; i = i + 1 {
      sum_y = sum_y + ds.y[sample_list[i]]
    }
    let mean_y = sum_y / n.to_double()
    let mut sse = 0.0
    for i = 0; i < n; i = i + 1 {
      let d = ds.y[sample_list[i]] - mean_y
      sse = sse + d * d
    }
    let node_risk = sse / n_total

    if depth >= max_depth || n < min_samples_split || sse <= 1.0e-12 {
      let id = nodes.length()
      nodes.push({
        is_leaf: true,
        feature: -1,
        threshold: 0.0,
        left: -1,
        right: -1,
        pred_class: 0,
        pred_value: mean_y,
        n_samples: n,
        node_risk,
      })
      return id
    }

    let mut best_reduction = 1.0e-12
    let mut best_feat = -1
    let mut best_thresh = 0.0

    for f = 0; f < ds.n_features; f = f + 1 {
      let sl = sorted_lists[f]
      // Center y around mean_y for numerical stability
      let mut left_sum = 0.0
      let mut left_sq = 0.0
      let mut right_sum = 0.0
      let mut right_sq = sse
      for i = 0; i < n - 1; i = i + 1 {
        let idx = sl[i]
        let yc = ds.y[idx] - mean_y
        left_sum = left_sum + yc
        left_sq = left_sq + yc * yc
        right_sum = right_sum - yc
        right_sq = right_sq - yc * yc

        let n_left = i + 1
        let n_right = n - n_left
        let v_cur = ds.x[idx][f]
        let v_nxt = ds.x[sl[i + 1]][f]
        if v_nxt - v_cur <= 1.0e-12 {
          continue
        }
        if n_left < min_samples_leaf || n_right < min_samples_leaf {
          continue
        }
        let l_sse = left_sq - (left_sum * left_sum) / n_left.to_double()
        let r_sse = right_sq - (right_sum * right_sum) / n_right.to_double()
        let reduction = sse - (l_sse + r_sse)
        if reduction > best_reduction {
          best_reduction = reduction
          best_feat = f
          best_thresh = 0.5 * (v_cur + v_nxt)
        }
      }
    }

    if best_feat == -1 {
      let id = nodes.length()
      nodes.push({
        is_leaf: true,
        feature: -1,
        threshold: 0.0,
        left: -1,
        right: -1,
        pred_class: 0,
        pred_value: mean_y,
        n_samples: n,
        node_risk,
      })
      return id
    }

    let (l_lists, r_lists) = partition_sorted_lists(
      sorted_lists,
      ds.x,
      best_feat,
      best_thresh,
      ds.n_train,
    )
    let id = nodes.length()
    nodes.push({
      is_leaf: false,
      feature: best_feat,
      threshold: best_thresh,
      left: -1,
      right: -1,
      pred_class: 0,
      pred_value: mean_y,
      n_samples: n,
      node_risk,
    })
    let lid = build(l_lists, depth + 1)
    let rid = build(r_lists, depth + 1)
    nodes[id].left = lid
    nodes[id].right = rid
    id
  }

  let root = build(root_sorted, 0)
  { task: Regression, n_train: ds.n_train, nodes, root }
}
