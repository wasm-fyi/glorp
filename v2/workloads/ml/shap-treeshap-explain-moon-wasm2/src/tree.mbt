// ============================================================================
// Decision Tree Ensemble Representation & Deterministic GBDT Builder
// ============================================================================

pub struct TreeNode {
  is_leaf : Bool
  feature : Int
  threshold : Double
  default_left : Bool
  left : Int
  right : Int
  cover : Double
  value : Double
}

pub struct Tree {
  nodes : Array[TreeNode]
  max_depth : Int
  base_offset : Double
}

pub struct SplitMix64 {
  mut state : UInt64
}

pub fn SplitMix64::new(seed : UInt64) -> SplitMix64 {
  { state: seed }
}

pub fn SplitMix64::next_u64(self : SplitMix64) -> UInt64 {
  self.state = self.state + 0x9E3779B97F4A7C15UL
  let mut z = self.state
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

pub fn SplitMix64::next_unit(self : SplitMix64) -> Double {
  (self.next_u64() >> 11).to_double() / 9007199254740992.0
}

pub fn SplitMix64::next_range(self : SplitMix64, lo : Double, hi : Double) -> Double {
  lo + (hi - lo) * self.next_unit()
}

fn build_subtree(
  nodes : Array[TreeNode],
  rng : SplitMix64,
  depth : Int,
  max_depth : Int,
  num_features : Int,
  cover : Double,
  tree_idx : Int,
) -> Int {
  let idx = nodes.length()
  // Early leaf stopping on low cover or max depth
  let stop_early = depth >= 2 && (cover < 18.0 || (depth >= 3 && rng.next_unit() < 0.22))
  if depth >= max_depth || stop_early {
    let leaf_val = rng.next_range(-1.4, 1.4) / (1.0 + 0.15 * tree_idx.to_double())
    nodes.push({
      is_leaf: true,
      feature: -1,
      threshold: 0.0,
      default_left: true,
      left: -1,
      right: -1,
      cover,
      value: leaf_val,
    })
    return idx
  }

  // Reserve slot before recursing into left and right children
  nodes.push({
    is_leaf: false,
    feature: 0,
    threshold: 0.0,
    default_left: true,
    left: -1,
    right: -1,
    cover,
    value: 0.0,
  })

  let feat = (rng.next_u64() % num_features.to_uint64()).to_int()
  let thresh = rng.next_range(-1.8, 1.8)
  let frac_left = rng.next_range(0.22, 0.78)
  let left_cover = cover * frac_left
  let right_cover = cover - left_cover
  let default_left = (rng.next_u64() & 1UL) == 0UL

  let left_idx = build_subtree(
    nodes,
    rng,
    depth + 1,
    max_depth,
    num_features,
    left_cover,
    tree_idx,
  )
  let right_idx = build_subtree(
    nodes,
    rng,
    depth + 1,
    max_depth,
    num_features,
    right_cover,
    tree_idx,
  )

  let expected_val = (
    nodes[left_idx].value * left_cover + nodes[right_idx].value * right_cover
  ) / cover

  nodes[idx] = {
    is_leaf: false,
    feature: feat,
    threshold: thresh,
    default_left,
    left: left_idx,
    right: right_idx,
    cover,
    value: expected_val,
  }
  idx
}

pub fn build_gbdt_ensemble(
  num_trees : Int,
  max_depth : Int,
  num_features : Int,
  seed : UInt64,
) -> Array[Tree] {
  let rng = SplitMix64::new(seed)
  let trees : Array[Tree] = []
  for t = 0; t < num_trees; t = t + 1 {
    let nodes : Array[TreeNode] = []
    let root_cover = 240.0 + rng.next_range(0.0, 120.0)
    let _ = build_subtree(nodes, rng, 0, max_depth, num_features, root_cover, t)
    trees.push({
      nodes,
      max_depth,
      base_offset: if t == 0 { 0.35 } else { 0.0 },
    })
  }
  trees
}

/// Evaluates a single tree on feature vector `x` (NaN routes along `default_left`).
pub fn predict_tree(tree : Tree, x : Array[Double]) -> Double {
  let mut idx = 0
  while !tree.nodes[idx].is_leaf {
    let node = tree.nodes[idx]
    let v = x[node.feature]
    if v.is_nan() {
      idx = if node.default_left { node.left } else { node.right }
    } else if v < node.threshold {
      idx = node.left
    } else {
      idx = node.right
    }
  }
  tree.nodes[idx].value + tree.base_offset
}

pub fn predict_ensemble(trees : Array[Tree], x : Array[Double]) -> Double {
  let mut total = 0.0
  for i = 0; i < trees.length(); i = i + 1 {
    total = total + predict_tree(trees[i], x)
  }
  total
}

/// Computes cover-weighted expected prediction of a tree (TreeSHAP base value).
pub fn tree_expected_value(tree : Tree) -> Double {
  tree.nodes[0].value + tree.base_offset
}
