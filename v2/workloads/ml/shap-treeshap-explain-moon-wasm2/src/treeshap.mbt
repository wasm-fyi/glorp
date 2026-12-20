// ============================================================================
// Lundberg's Exact Polynomial-Time TreeSHAP Algorithm (EXTEND / UNWIND)
// ============================================================================

pub struct PathElement {
  mut feature_index : Int
  mut zero_fraction : Double
  mut one_fraction : Double
  mut pweight : Double
}

fn copy_path(src : Array[PathElement], unique_depth : Int) -> Array[PathElement] {
  let dst : Array[PathElement] = []
  for i = 0; i <= unique_depth; i = i + 1 {
    let el = src[i]
    dst.push({
      feature_index: el.feature_index,
      zero_fraction: el.zero_fraction,
      one_fraction: el.one_fraction,
      pweight: el.pweight,
    })
  }
  dst.push({
    feature_index: -1,
    zero_fraction: 0.0,
    one_fraction: 0.0,
    pweight: 0.0,
  })
  dst
}

/// Extends the subset polynomial weights along the active path with a new feature split.
fn extend_path(
  unique_path : Array[PathElement],
  unique_depth : Int,
  zero_fraction : Double,
  one_fraction : Double,
  feature_index : Int,
) -> Unit {
  unique_path[unique_depth].feature_index = feature_index
  unique_path[unique_depth].zero_fraction = zero_fraction
  unique_path[unique_depth].one_fraction = one_fraction
  unique_path[unique_depth].pweight = if unique_depth == 0 { 1.0 } else { 0.0 }

  let mut i = unique_depth - 1
  while i >= 0 {
    let d_ud = (unique_depth + 1).to_double()
    let d_i1 = (i + 1).to_double()
    let d_ui = (unique_depth - i).to_double()
    unique_path[i + 1].pweight = unique_path[i + 1].pweight +
      one_fraction * unique_path[i].pweight * d_i1 / d_ud
    unique_path[i].pweight = zero_fraction * unique_path[i].pweight * d_ui / d_ud
    i = i - 1
  }
}

/// Unwinds a previously added path element at index `path_index` from the polynomial.
fn unwind_path(
  unique_path : Array[PathElement],
  unique_depth : Int,
  path_index : Int,
) -> Unit {
  let one = unique_path[path_index].one_fraction
  let zero = unique_path[path_index].zero_fraction
  let mut next_one_portion = unique_path[unique_depth].pweight
  let d_ud1 = (unique_depth + 1).to_double()

  let mut i = unique_depth - 1
  while i >= 0 {
    if one != 0.0 {
      let tmp = unique_path[i].pweight
      unique_path[i].pweight = next_one_portion * d_ud1 / ((i + 1).to_double() * one)
      next_one_portion = tmp -
        unique_path[i].pweight * zero * (unique_depth - i).to_double() / d_ud1
    } else {
      unique_path[i].pweight = unique_path[i].pweight * d_ud1 /
        (zero * (unique_depth - i).to_double())
    }
    i = i - 1
  }

  for j = path_index; j < unique_depth; j = j + 1 {
    unique_path[j].feature_index = unique_path[j + 1].feature_index
    unique_path[j].zero_fraction = unique_path[j + 1].zero_fraction
    unique_path[j].one_fraction = unique_path[j + 1].one_fraction
  }
}

/// Computes the sum of Shapley weights if element `path_index` were unwound (without mutating).
fn unwound_path_sum(
  unique_path : Array[PathElement],
  unique_depth : Int,
  path_index : Int,
) -> Double {
  let one = unique_path[path_index].one_fraction
  let zero = unique_path[path_index].zero_fraction
  let mut next_one_portion = unique_path[unique_depth].pweight
  let d_ud1 = (unique_depth + 1).to_double()
  let mut total = 0.0

  if one != 0.0 {
    let mut i = unique_depth - 1
    while i >= 0 {
      let new_weight = next_one_portion * d_ud1 / ((i + 1).to_double() * one)
      total = total + new_weight
      next_one_portion = unique_path[i].pweight -
        new_weight * zero * (unique_depth - i).to_double() / d_ud1
      i = i - 1
    }
  } else {
    let mut i = unique_depth - 1
    while i >= 0 {
      total = total +
        unique_path[i].pweight * d_ud1 / (zero * (unique_depth - i).to_double())
      i = i - 1
    }
  }
  total
}

fn tree_shap_recurse(
  tree : Tree,
  node_idx : Int,
  x : Array[Double],
  phi : Array[Double],
  unique_depth_in : Int,
  parent_unique_path : Array[PathElement],
  parent_zero_fraction : Double,
  parent_one_fraction : Double,
  parent_feature_index : Int,
) -> Unit {
  let unique_path = copy_path(parent_unique_path, unique_depth_in)
  let mut unique_depth = unique_depth_in

  if parent_feature_index != -1 {
    extend_path(
      unique_path,
      unique_depth,
      parent_zero_fraction,
      parent_one_fraction,
      parent_feature_index,
    )
  }

  let node = tree.nodes[node_idx]
  if node.is_leaf {
    for i = 1; i <= unique_depth; i = i + 1 {
      let w = unwound_path_sum(unique_path, unique_depth, i)
      let el = unique_path[i]
      phi[el.feature_index] = phi[el.feature_index] +
        w * (el.one_fraction - el.zero_fraction) * node.value
    }
    return
  }

  let split_feat = node.feature
  let left_idx = node.left
  let right_idx = node.right
  let v = x[split_feat]

  let hot_index = if v.is_nan() {
    if node.default_left { left_idx } else { right_idx }
  } else if v < node.threshold {
    left_idx
  } else {
    right_idx
  }
  let cold_index = if hot_index == left_idx { right_idx } else { left_idx }

  let mut incoming_zero_fraction = 1.0
  let mut incoming_one_fraction = 1.0
  let mut path_index = -1

  for i = 1; i <= unique_depth; i = i + 1 {
    if unique_path[i].feature_index == split_feat {
      path_index = i
      break
    }
  }

  if path_index != -1 {
    incoming_zero_fraction = unique_path[path_index].zero_fraction
    incoming_one_fraction = unique_path[path_index].one_fraction
    unwind_path(unique_path, unique_depth, path_index)
    unique_depth = unique_depth - 1
  }

  let node_cover = node.cover
  let hot_zero = tree.nodes[hot_index].cover / node_cover
  let cold_zero = tree.nodes[cold_index].cover / node_cover

  tree_shap_recurse(
    tree,
    hot_index,
    x,
    phi,
    unique_depth + 1,
    unique_path,
    incoming_zero_fraction * hot_zero,
    incoming_one_fraction,
    split_feat,
  )

  tree_shap_recurse(
    tree,
    cold_index,
    x,
    phi,
    unique_depth + 1,
    unique_path,
    incoming_zero_fraction * cold_zero,
    0.0,
    split_feat,
  )
}

/// Computes exact TreeSHAP attributions `phi` across the entire tree ensemble.
/// Returns `(base_value, prediction_sum)`.
pub fn explain_ensemble(
  trees : Array[Tree],
  x : Array[Double],
  phi : Array[Double],
) -> (Double, Double) {
  for i = 0; i < phi.length(); i = i + 1 {
    phi[i] = 0.0
  }

  let mut base_value = 0.0
  for t = 0; t < trees.length(); t = t + 1 {
    let tree = trees[t]
    base_value = base_value + tree_expected_value(tree)
    let init_path : Array[PathElement] = []
    for k = 0; k < tree.max_depth + 4; k = k + 1 {
      init_path.push({
        feature_index: -1,
        zero_fraction: 0.0,
        one_fraction: 0.0,
        pweight: if k == 0 { 1.0 } else { 0.0 },
      })
    }
    tree_shap_recurse(tree, 0, x, phi, 0, init_path, 1.0, 1.0, -1)
  }

  let mut phi_sum = base_value
  for i = 0; i < phi.length(); i = i + 1 {
    phi_sum = phi_sum + phi[i]
  }
  (base_value, phi_sum)
}
