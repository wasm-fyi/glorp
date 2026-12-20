// ============================================================================
// Deterministic Synthetic Classification & Regression Datasets (Train + Val)
// ============================================================================

priv struct ClsDataset {
  n_train : Int
  n_val : Int
  n_features : Int
  n_classes : Int
  x : Array[Array[Double]]
  y : Array[Int]
}

priv struct RegDataset {
  n_train : Int
  n_val : Int
  n_features : Int
  x : Array[Array[Double]]
  y : Array[Double]
}

fn next_rand(rng : Ref[UInt64]) -> Double {
  rng.val = rng.val * 6364136223846793005UL + 1442695040888963407UL
  let bits = (rng.val >> 11) & 0x1FFFFFFFFFFFFFUL
  bits.to_double() / 9007199254740992.0
}

fn make_nonlinear_cls(
  n_train : Int,
  n_val : Int,
  n_features : Int,
  n_classes : Int,
  seed : UInt64,
) -> ClsDataset {
  let rng : Ref[UInt64] = { val: seed }
  let total = n_train + n_val
  let x : Array[Array[Double]] = []
  let y : Array[Int] = []
  for i = 0; i < total; i = i + 1 {
    let row = Array::make(n_features, 0.0)
    for f = 0; f < n_features; f = f + 1 {
      row[f] = next_rand(rng) * 2.0 - 1.0
    }
    let r2 = row[0] * row[0] + row[1] * row[1]
    let xor_val = row[2] * row[3]
    let mut cls = if n_classes == 3 {
      if r2 < 0.42 {
        0
      } else if xor_val > 0.05 {
        1
      } else {
        2
      }
    } else {
      let q0 = if row[0] + 0.4 * row[2] >= 0.0 { 1 } else { 0 }
      let q1 = if row[1] - 0.3 * row[3] >= 0.0 { 2 } else { 0 }
      (q0 + q1) % n_classes
    }
    // Inject ~8% deterministic label noise so pruning actually helps generalization
    if next_rand(rng) < 0.08 {
      cls = (cls + 1) % n_classes
    }
    x.push(row)
    y.push(cls)
  }
  { n_train, n_val, n_features, n_classes, x, y }
}

fn make_friedman_reg(
  n_train : Int,
  n_val : Int,
  n_features : Int,
  seed : UInt64,
) -> RegDataset {
  let rng : Ref[UInt64] = { val: seed }
  let total = n_train + n_val
  let x : Array[Array[Double]] = []
  let y : Array[Double] = []
  for i = 0; i < total; i = i + 1 {
    let row = Array::make(n_features, 0.0)
    for f = 0; f < n_features; f = f + 1 {
      row[f] = next_rand(rng)
    }
    let s = @math.sin(3.141592653589793 * row[0] * row[1])
    let d = row[2] - 0.5
    let noise = (next_rand(rng) - 0.5) * 2.5
    let target = 10.0 * s + 20.0 * d * d + 10.0 * row[3] + 5.0 * row[4] + noise
    x.push(row)
    y.push(target)
  }
  { n_train, n_val, n_features, x, y }
}
