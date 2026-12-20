// ============================================================================
// Minimal Cost-Complexity Alpha Pruning & Validation Selection
// ============================================================================

priv struct PruneStep {
  alpha : Double
  leaf_count : Int
  train_risk : Double
  val_metric : Double // accuracy for cls, negative MSE for reg
  pruned_node : Int
}

fn clone_tree(t : CartTree) -> CartTree {
  let nodes = Array::makei(t.nodes.length(), fn(i) {
    let nd = t.nodes[i]
    {
      is_leaf: nd.is_leaf,
      feature: nd.feature,
      threshold: nd.threshold,
      left: nd.left,
      right: nd.right,
      pred_class: nd.pred_class,
      pred_value: nd.pred_value,
      n_samples: nd.n_samples,
      node_risk: nd.node_risk,
    }
  })
  { task: t.task, n_train: t.n_train, nodes, root: t.root }
}

fn predict_sample_cls(t : CartTree, row : Array[Double]) -> Int {
  let mut cur = t.root
  while !t.nodes[cur].is_leaf {
    let nd = t.nodes[cur]
    if row[nd.feature] <= nd.threshold {
      cur = nd.left
    } else {
      cur = nd.right
    }
  }
  t.nodes[cur].pred_class
}

fn predict_sample_reg(t : CartTree, row : Array[Double]) -> Double {
  let mut cur = t.root
  while !t.nodes[cur].is_leaf {
    let nd = t.nodes[cur]
    if row[nd.feature] <= nd.threshold {
      cur = nd.left
    } else {
      cur = nd.right
    }
  }
  t.nodes[cur].pred_value
}

fn eval_cls_accuracy(
  t : CartTree,
  ds : ClsDataset,
  start : Int,
  end_idx : Int,
) -> Double {
  let mut ok = 0
  for i = start; i < end_idx; i = i + 1 {
    if predict_sample_cls(t, ds.x[i]) == ds.y[i] {
      ok = ok + 1
    }
  }
  ok.to_double() / (end_idx - start).to_double()
}

fn eval_reg_mse(
  t : CartTree,
  ds : RegDataset,
  start : Int,
  end_idx : Int,
) -> Double {
  let mut sse = 0.0
  for i = start; i < end_idx; i = i + 1 {
    let d = predict_sample_reg(t, ds.x[i]) - ds.y[i]
    sse = sse + d * d
  }
  sse / (end_idx - start).to_double()
}

fn compute_subtree_stats(
  t : CartTree,
  leaves_out : Array[Int],
  risk_out : Array[Double],
) -> Unit {
  fn dfs(u : Int) -> Unit {
    let nd = t.nodes[u]
    if nd.is_leaf {
      leaves_out[u] = 1
      risk_out[u] = nd.node_risk
      return
    }
    dfs(nd.left)
    dfs(nd.right)
    leaves_out[u] = leaves_out[nd.left] + leaves_out[nd.right]
    risk_out[u] = risk_out[nd.left] + risk_out[nd.right]
  }
  dfs(t.root)
}

fn collect_active_nodes(t : CartTree) -> Int {
  // BFS using Deque to count reachable active nodes in current tree
  let q : @deque.Deque[Int] = @deque.Deque([], capacity=32)
  q.push_back(t.root)
  let mut cnt = 0
  while !q.is_empty() {
    let u = q.pop_front().unwrap()
    cnt = cnt + 1
    let nd = t.nodes[u]
    if !nd.is_leaf {
      q.push_back(nd.left)
      q.push_back(nd.right)
    }
  }
  cnt
}

fn cost_complexity_prune_cls(
  base : CartTree,
  ds : ClsDataset,
) -> (Array[PruneStep], CartTree) {
  let cur = clone_tree(base)
  let m = cur.nodes.length()
  let sub_leaves = Array::make(m, 0)
  let sub_risk = Array::make(m, 0.0)
  let steps : Array[PruneStep] = []

  let mut best_tree = clone_tree(cur)
  let mut best_val = eval_cls_accuracy(cur, ds, ds.n_train, ds.n_train + ds.n_val)
  compute_subtree_stats(cur, sub_leaves, sub_risk)
  steps.push({
    alpha: 0.0,
    leaf_count: sub_leaves[cur.root],
    train_risk: sub_risk[cur.root],
    val_metric: best_val,
    pruned_node: -1,
  })

  while !cur.nodes[cur.root].is_leaf {
    compute_subtree_stats(cur, sub_leaves, sub_risk)
    let mut min_g = 1.0e30
    let mut min_node = -1
    // Traverse reachable internal nodes
    let q : @deque.Deque[Int] = @deque.Deque([], capacity=32)
    q.push_back(cur.root)
    while !q.is_empty() {
      let u = q.pop_front().unwrap()
      let nd = cur.nodes[u]
      if !nd.is_leaf {
        let denom = (sub_leaves[u] - 1).to_double()
        let g = (nd.node_risk - sub_risk[u]) / denom
        if g < min_g - 1.0e-12 || (g <= min_g + 1.0e-12 && sub_leaves[u] > (if min_node >= 0 { sub_leaves[min_node] } else { 0 })) {
          min_g = g
          min_node = u
        }
        q.push_back(nd.left)
        q.push_back(nd.right)
      }
    }
    if min_node < 0 {
      break
    }
    cur.nodes[min_node].is_leaf = true
    cur.nodes[min_node].left = -1
    cur.nodes[min_node].right = -1

    compute_subtree_stats(cur, sub_leaves, sub_risk)
    let val_acc = eval_cls_accuracy(cur, ds, ds.n_train, ds.n_train + ds.n_val)
    if val_acc > best_val + 1.0e-12 {
      best_val = val_acc
      best_tree = clone_tree(cur)
    }
    steps.push({
      alpha: min_g,
      leaf_count: sub_leaves[cur.root],
      train_risk: sub_risk[cur.root],
      val_metric: val_acc,
      pruned_node: min_node,
    })
  }
  (steps, best_tree)
}

fn cost_complexity_prune_reg(
  base : CartTree,
  ds : RegDataset,
) -> (Array[PruneStep], CartTree) {
  let cur = clone_tree(base)
  let m = cur.nodes.length()
  let sub_leaves = Array::make(m, 0)
  let sub_risk = Array::make(m, 0.0)
  let steps : Array[PruneStep] = []

  let mut best_tree = clone_tree(cur)
  let mut best_val_neg_mse = -eval_reg_mse(cur, ds, ds.n_train, ds.n_train + ds.n_val)
  compute_subtree_stats(cur, sub_leaves, sub_risk)
  steps.push({
    alpha: 0.0,
    leaf_count: sub_leaves[cur.root],
    train_risk: sub_risk[cur.root],
    val_metric: best_val_neg_mse,
    pruned_node: -1,
  })

  while !cur.nodes[cur.root].is_leaf {
    compute_subtree_stats(cur, sub_leaves, sub_risk)
    let mut min_g = 1.0e30
    let mut min_node = -1
    let q : @deque.Deque[Int] = @deque.Deque([], capacity=32)
    q.push_back(cur.root)
    while !q.is_empty() {
      let u = q.pop_front().unwrap()
      let nd = cur.nodes[u]
      if !nd.is_leaf {
        let denom = (sub_leaves[u] - 1).to_double()
        let g = (nd.node_risk - sub_risk[u]) / denom
        if g < min_g - 1.0e-12 || (g <= min_g + 1.0e-12 && sub_leaves[u] > (if min_node >= 0 { sub_leaves[min_node] } else { 0 })) {
          min_g = g
          min_node = u
        }
        q.push_back(nd.left)
        q.push_back(nd.right)
      }
    }
    if min_node < 0 {
      break
    }
    cur.nodes[min_node].is_leaf = true
    cur.nodes[min_node].left = -1
    cur.nodes[min_node].right = -1

    compute_subtree_stats(cur, sub_leaves, sub_risk)
    let val_neg_mse = -eval_reg_mse(cur, ds, ds.n_train, ds.n_train + ds.n_val)
    if val_neg_mse > best_val_neg_mse + 1.0e-12 {
      best_val_neg_mse = val_neg_mse
      best_tree = clone_tree(cur)
    }
    steps.push({
      alpha: min_g,
      leaf_count: sub_leaves[cur.root],
      train_risk: sub_risk[cur.root],
      val_metric: val_neg_mse,
      pruned_node: min_node,
    })
  }
  (steps, best_tree)
}
