pub fn softmax_row(
  logits : FixedArray[Double],
  offset : Int,
  num_classes : Int,
  temp : Double,
) -> FixedArray[Double] {
  let probs = FixedArray::make(num_classes, 0.0)
  let mut max_l = logits[offset] / temp
  for c = 1; c < num_classes; c = c + 1 {
    let v = logits[offset + c] / temp
    if v > max_l {
      max_l = v
    }
  }
  let mut sum = 0.0
  for c = 0; c < num_classes; c = c + 1 {
    let e = @math.exp(logits[offset + c] / temp - max_l)
    probs[c] = e
    sum = sum + e
  }
  let inv = 1.0 / sum
  for c = 0; c < num_classes; c = c + 1 {
    probs[c] = probs[c] * inv
  }
  probs
}

pub fn sort_classes_desc(
  probs : FixedArray[Double],
  num_classes : Int,
) -> (FixedArray[Int], FixedArray[Double]) {
  let idx = FixedArray::make(num_classes, 0)
  let p = FixedArray::make(num_classes, 0.0)
  for c = 0; c < num_classes; c = c + 1 {
    idx[c] = c
    p[c] = probs[c]
  }
  for i = 1; i < num_classes; i = i + 1 {
    let key_p = p[i]
    let key_i = idx[i]
    let mut j = i - 1
    while j >= 0 && p[j] < key_p {
      p[j + 1] = p[j]
      idx[j + 1] = idx[j]
      j = j - 1
    }
    p[j + 1] = key_p
    idx[j + 1] = key_i
  }
  (idx, p)
}

/// Computes randomized APS (lam_reg = 0) or RAPS (lam_reg > 0) non-conformity score.
pub fn compute_raps_score(
  probs : FixedArray[Double],
  num_classes : Int,
  true_class : Int,
  u_rand : Double,
  lam_reg : Double,
  k_reg : Int,
) -> Double {
  let (order, sorted_p) = sort_classes_desc(probs, num_classes)
  let mut cum = 0.0
  for r = 0; r < num_classes; r = r + 1 {
    let cls = order[r]
    if cls == true_class {
      let rank_1 = r + 1
      let reg = if lam_reg > 0.0 && rank_1 > k_reg {
        lam_reg * (rank_1 - k_reg).to_double()
      } else {
        0.0
      }
      return cum + u_rand * sorted_p[r] + reg
    }
    cum = cum + sorted_p[r]
  }
  1.0 + lam_reg * num_classes.to_double()
}

pub fn sort_doubles_asc(arr : FixedArray[Double], len : Int) -> Unit {
  for i = 1; i < len; i = i + 1 {
    let key = arr[i]
    let mut j = i - 1
    while j >= 0 && arr[j] > key {
      arr[j + 1] = arr[j]
      j = j - 1
    }
    arr[j + 1] = key
  }
}

/// Exact split-conformal finite-sample order statistic: ceil((n + 1)(1 - alpha)) / n.
pub fn finite_sample_quantile(
  scores : FixedArray[Double],
  n : Int,
  alpha : Double,
) -> Double {
  let copy = FixedArray::make(n, 0.0)
  for i = 0; i < n; i = i + 1 {
    copy[i] = scores[i]
  }
  sort_doubles_asc(copy, n)
  let target = (n + 1).to_double() * (1.0 - alpha)
  let mut k = target.to_int()
  if k.to_double() < target {
    k = k + 1
  }
  let mut idx = k - 1
  if idx < 0 {
    idx = 0
  }
  if idx >= n {
    idx = n - 1
  }
  copy[idx]
}

/// Constructs prediction set C(x) under APS/RAPS threshold q_hat.
pub fn predict_raps_set(
  probs : FixedArray[Double],
  num_classes : Int,
  q_hat : Double,
  u_rand : Double,
  lam_reg : Double,
  k_reg : Int,
) -> Array[Int] {
  let (order, sorted_p) = sort_classes_desc(probs, num_classes)
  let pred : Array[Int] = []
  let mut cum = 0.0
  for r = 0; r < num_classes; r = r + 1 {
    let rank_1 = r + 1
    let reg = if lam_reg > 0.0 && rank_1 > k_reg {
      lam_reg
    } else {
      0.0
    }
    let next_cum = cum + sorted_p[r] + reg
    // Randomized boundary check matching Angelopoulos et al. (2021)
    if next_cum - u_rand * sorted_p[r] <= q_hat || pred.length() == 0 {
      pred.push(order[r])
      cum = next_cum
      if cum > q_hat {
        break
      }
    } else {
      break
    }
  }
  pred
}
