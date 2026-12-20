// Merging t-digest with k1 arcsine scale function and WasmGC hierarchical merge tree

priv struct Centroid {
  mean : Double
  weight : Double
}

priv struct TDigest {
  compression : Double
  mut centroids : Array[Centroid]
  mut unmerged : Array[Centroid]
  mut total_weight : Double
  mut unmerged_weight : Double
  mut min_val : Double
  mut max_val : Double
  mut forward : Bool
}

priv enum MergeTree {
  Leaf(TDigest)
  Node(MergeTree, MergeTree)
}

let pi : Double = 3.14159265358979323846

fn scale_k(q : Double, delta : Double) -> Double {
  let clamped = if q <= 0.0 {
    0.0
  } else if q >= 1.0 {
    1.0
  } else {
    q
  }
  (delta / (2.0 * pi)) * @math.asin(2.0 * clamped - 1.0)
}

fn inv_scale_k(k : Double, delta : Double) -> Double {
  let limit = delta * 0.25
  if k <= -limit {
    0.0
  } else if k >= limit {
    1.0
  } else {
    0.5 * (@math.sin(2.0 * pi * k / delta) + 1.0)
  }
}

fn max_centroid_weight(q : Double, total_w : Double, delta : Double) -> Double {
  let k = scale_k(q, delta)
  let q_next = inv_scale_k(k + 1.0, delta)
  let w = total_w * (q_next - q)
  if w < 1.0 { 1.0 } else { w }
}

fn TDigest::new(compression : Double) -> TDigest {
  {
    compression,
    centroids: [],
    unmerged: [],
    total_weight: 0.0,
    unmerged_weight: 0.0,
    min_val: 1.0e308,
    max_val: -1.0e308,
    forward: true,
  }
}

fn sort_centroids(arr : Array[Centroid]) -> Unit {
  let n = arr.length()
  if n <= 1 {
    return
  }
  // Bottom-up merge sort for deterministic O(N log N) ordering
  let scratch : Array[Centroid] = Array::make(n, { mean: 0.0, weight: 0.0 })
  let mut width = 1
  while width < n {
    let mut i = 0
    while i < n {
      let mid = if i + width < n { i + width } else { n }
      let right = if i + 2 * width < n { i + 2 * width } else { n }
      let mut l = i
      let mut r = mid
      let mut k = i
      while l < mid && r < right {
        if arr[l].mean <= arr[r].mean {
          scratch[k] = arr[l]
          l = l + 1
        } else {
          scratch[k] = arr[r]
          r = r + 1
        }
        k = k + 1
      }
      while l < mid {
        scratch[k] = arr[l]
        l = l + 1
        k = k + 1
      }
      while r < right {
        scratch[k] = arr[r]
        r = r + 1
        k = k + 1
      }
      let mut p = i
      while p < right {
        arr[p] = scratch[p]
        p = p + 1
      }
      i = i + 2 * width
    }
    width = width * 2
  }
}

fn TDigest::compress(self : TDigest) -> Unit {
  if self.unmerged.length() == 0 && self.centroids.length() <= 1 {
    return
  }
  let combined : Array[Centroid] = []
  let mut i = 0
  while i < self.centroids.length() {
    combined.push(self.centroids[i])
    i = i + 1
  }
  i = 0
  while i < self.unmerged.length() {
    combined.push(self.unmerged[i])
    i = i + 1
  }
  self.unmerged = []
  self.total_weight = self.total_weight + self.unmerged_weight
  self.unmerged_weight = 0.0

  if combined.length() == 0 {
    self.centroids = []
    return
  }

  sort_centroids(combined)
  let total_w = self.total_weight
  let delta = self.compression
  let merged : Array[Centroid] = []

  if self.forward {
    let mut cur_mean = combined[0].mean
    let mut cur_weight = combined[0].weight
    let mut weight_so_far = 0.0
    let mut k_limit = scale_k((weight_so_far + cur_weight) / total_w, delta) + 1.0
    let mut idx = 1
    while idx < combined.length() {
      let c = combined[idx]
      let proposed_q = (weight_so_far + cur_weight + c.weight) / total_w
      let k_next = scale_k(proposed_q, delta)
      if k_next <= k_limit {
        let new_w = cur_weight + c.weight
        cur_mean = cur_mean + (c.mean - cur_mean) * (c.weight / new_w)
        cur_weight = new_w
      } else {
        merged.push({ mean: cur_mean, weight: cur_weight })
        weight_so_far = weight_so_far + cur_weight
        k_limit = scale_k(weight_so_far / total_w, delta) + 1.0
        cur_mean = c.mean
        cur_weight = c.weight
      }
      idx = idx + 1
    }
    merged.push({ mean: cur_mean, weight: cur_weight })
  } else {
    // Reverse pass for symmetric tail resolution
    let last = combined.length() - 1
    let mut cur_mean = combined[last].mean
    let mut cur_weight = combined[last].weight
    let mut weight_so_far = 0.0
    let mut k_limit = scale_k(1.0 - (weight_so_far + cur_weight) / total_w, delta) - 1.0
    let rev : Array[Centroid] = []
    let mut idx = last - 1
    while idx >= 0 {
      let c = combined[idx]
      let proposed_q = 1.0 - (weight_so_far + cur_weight + c.weight) / total_w
      let k_next = scale_k(proposed_q, delta)
      if k_next >= k_limit {
        let new_w = cur_weight + c.weight
        cur_mean = cur_mean + (c.mean - cur_mean) * (c.weight / new_w)
        cur_weight = new_w
      } else {
        rev.push({ mean: cur_mean, weight: cur_weight })
        weight_so_far = weight_so_far + cur_weight
        k_limit = scale_k(1.0 - weight_so_far / total_w, delta) - 1.0
        cur_mean = c.mean
        cur_weight = c.weight
      }
      idx = idx - 1
    }
    rev.push({ mean: cur_mean, weight: cur_weight })
    let mut j = rev.length() - 1
    while j >= 0 {
      merged.push(rev[j])
      j = j - 1
    }
  }

  self.forward = !self.forward
  self.centroids = merged
  ignore(max_centroid_weight(0.5, total_w, delta))
}

fn TDigest::add(self : TDigest, value : Double, weight : Double) -> Unit {
  if value < self.min_val {
    self.min_val = value
  }
  if value > self.max_val {
    self.max_val = value
  }
  self.unmerged.push({ mean: value, weight })
  self.unmerged_weight = self.unmerged_weight + weight
  let max_buf = (self.compression * 5.0).to_int()
  if self.unmerged.length() >= max_buf {
    self.compress()
  }
}

fn TDigest::merge_two(a : TDigest, b : TDigest) -> TDigest {
  a.compress()
  b.compress()
  let out = TDigest::new(a.compression)
  out.min_val = if a.min_val < b.min_val { a.min_val } else { b.min_val }
  out.max_val = if a.max_val > b.max_val { a.max_val } else { b.max_val }
  let mut i = 0
  while i < a.centroids.length() {
    let c = a.centroids[i]
    out.unmerged.push(c)
    out.unmerged_weight = out.unmerged_weight + c.weight
    i = i + 1
  }
  i = 0
  while i < b.centroids.length() {
    let c = b.centroids[i]
    out.unmerged.push(c)
    out.unmerged_weight = out.unmerged_weight + c.weight
    i = i + 1
  }
  out.compress()
  out
}

fn merge_tree_eval(tree : MergeTree) -> TDigest {
  match tree {
    Leaf(d) => {
      d.compress()
      d
    }
    Node(left, right) => {
      let l = merge_tree_eval(left)
      let r = merge_tree_eval(right)
      TDigest::merge_two(l, r)
    }
  }
}

fn TDigest::quantile(self : TDigest, q : Double) -> Double {
  self.compress()
  let n = self.centroids.length()
  if n == 0 {
    return 0.0
  }
  if n == 1 {
    return self.centroids[0].mean
  }
  if q <= 0.0 {
    return self.min_val
  }
  if q >= 1.0 {
    return self.max_val
  }

  let total = self.total_weight
  let index = q * total
  let first = self.centroids[0]
  if index < first.weight * 0.5 {
    let frac = index / (first.weight * 0.5)
    return self.min_val + (first.mean - self.min_val) * frac
  }

  let mut weight_so_far = first.weight * 0.5
  let mut i = 0
  while i < n - 1 {
    let c0 = self.centroids[i]
    let c1 = self.centroids[i + 1]
    let dw = (c0.weight + c1.weight) * 0.5
    if weight_so_far + dw > index {
      let z1 = index - weight_so_far
      let z2 = weight_so_far + dw - index
      if c0.weight == 1.0 && z1 < 0.5 {
        return c0.mean
      }
      if c1.weight == 1.0 && z2 < 0.5 {
        return c1.mean
      }
      return (c0.mean * z2 + c1.mean * z1) / dw
    }
    weight_so_far = weight_so_far + dw
    i = i + 1
  }

  let last = self.centroids[n - 1]
  let rem = total - weight_so_far
  if rem <= 0.0 {
    return self.max_val
  }
  let frac = (index - weight_so_far) / rem
  last.mean + (self.max_val - last.mean) * frac
}

fn TDigest::cdf(self : TDigest, x : Double) -> Double {
  self.compress()
  let n = self.centroids.length()
  if n == 0 {
    return 0.0
  }
  if x <= self.min_val {
    return 0.0
  }
  if x >= self.max_val {
    return 1.0
  }
  let total = self.total_weight
  let first = self.centroids[0]
  if x < first.mean {
    let denom = first.mean - self.min_val
    if denom <= 0.0 {
      return 0.5 * first.weight / total
    }
    return ((x - self.min_val) / denom) * (first.weight * 0.5) / total
  }
  let mut weight_so_far = first.weight * 0.5
  let mut i = 0
  while i < n - 1 {
    let c0 = self.centroids[i]
    let c1 = self.centroids[i + 1]
    let dw = (c0.weight + c1.weight) * 0.5
    if x < c1.mean {
      let denom = c1.mean - c0.mean
      let frac = if denom <= 0.0 { 0.5 } else { (x - c0.mean) / denom }
      return (weight_so_far + dw * frac) / total
    }
    weight_so_far = weight_so_far + dw
    i = i + 1
  }
  let last = self.centroids[n - 1]
  let denom = self.max_val - last.mean
  if denom <= 0.0 {
    return 1.0
  }
  (weight_so_far + ((x - last.mean) / denom) * (last.weight * 0.5)) / total
}

fn TDigest::tail_summary(self : TDigest) -> (Double, Double, Double, Double) {
  (
    self.quantile(0.50),
    self.quantile(0.95),
    self.quantile(0.99),
    self.quantile(0.999),
  )
}
