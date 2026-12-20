pub enum VPNode {
  Empty
  Leaf(Array[MetricPoint])
  Internal(MetricPoint, Double, VPNode, VPNode)
}

#derive(Eq)
pub struct KnnCand {
  dist : Double
  id : Int
}

// Max-heap ordering: largest distance on top so we can evict worst candidate in O(log k)
pub impl Compare for KnnCand with compare(self, other) {
  if self.dist > other.dist {
    1
  } else if self.dist < other.dist {
    -1
  } else if self.id > other.id {
    1
  } else if self.id < other.id {
    -1
  } else {
    0
  }
}

pub struct VPTree {
  root : VPNode
  metric : MetricFn
}

fn select_vantage_index(
  pts : Array[MetricPoint],
  metric : MetricFn,
  seed : Ref[UInt64],
) -> Int {
  let n = pts.length()
  if n <= 3 {
    return 0
  }
  let samples = if n < 12 { n } else { 12 }
  let mut best_idx = 0
  let mut best_var = -1.0
  for s = 0; s < samples; s = s + 1 {
    seed.val = seed.val * 6364136223846793005UL + 1442695040888963407UL
    let cand_idx = (seed.val >> 33).to_int() % n
    let vp = pts[cand_idx]
    let mut sum = 0.0
    let mut sum2 = 0.0
    let eval_cnt = if n < 24 { n } else { 24 }
    for j = 0; j < eval_cnt; j = j + 1 {
      let target_idx = (j * 97 + s * 13) % n
      let d = metric(vp, pts[target_idx])
      sum += d
      sum2 += d * d
    }
    let mean = sum / eval_cnt.to_double()
    let variance = sum2 / eval_cnt.to_double() - mean * mean
    if variance > best_var {
      best_var = variance
      best_idx = cand_idx
    }
  }
  best_idx
}

fn build_vp_node(
  pts : Array[MetricPoint],
  metric : MetricFn,
  leaf_cap : Int,
  seed : Ref[UInt64],
) -> VPNode {
  let n = pts.length()
  if n == 0 {
    return Empty
  }
  if n <= leaf_cap {
    return Leaf(pts)
  }
  let vp_idx = select_vantage_index(pts, metric, seed)
  let vp = pts[vp_idx]
  let rest : Array[(Double, MetricPoint)] = []
  for i = 0; i < n; i = i + 1 {
    if i != vp_idx {
      rest.push((metric(vp, pts[i]), pts[i]))
    }
  }
  rest.sort_by(fn(a, b) {
    if a.0 < b.0 {
      -1
    } else if a.0 > b.0 {
      1
    } else if a.1.id < b.1.id {
      -1
    } else if a.1.id > b.1.id {
      1
    } else {
      0
    }
  })
  let m = rest.length()
  let mid = m / 2
  let mu = if mid < m { rest[mid].0 } else { 0.0 }
  let left_pts : Array[MetricPoint] = []
  let right_pts : Array[MetricPoint] = []
  for i = 0; i < m; i = i + 1 {
    if i < mid {
      left_pts.push(rest[i].1)
    } else {
      right_pts.push(rest[i].1)
    }
  }
  let left_node = build_vp_node(left_pts, metric, leaf_cap, seed)
  let right_node = build_vp_node(right_pts, metric, leaf_cap, seed)
  Internal(vp, mu, left_node, right_node)
}

pub fn VPTree::build(
  pts : Array[MetricPoint],
  metric : MetricFn,
  leaf_cap : Int,
) -> VPTree {
  let seed : Ref[UInt64] = { val: 0x5650547265653031UL }
  let root = build_vp_node(pts, metric, leaf_cap, seed)
  { root, metric }
}

fn consider_candidate(
  pq : @priority_queue.PriorityQueue[KnnCand],
  k : Int,
  tau_ref : Ref[Double],
  d : Double,
  id : Int,
) -> Unit {
  if pq.length() < k {
    pq.push({ dist: d, id })
    if pq.length() == k {
      match pq.peek() {
        Some(top) => tau_ref.val = top.dist
        None => ()
      }
    }
  } else if d < tau_ref.val {
    let _ = pq.pop()
    pq.push({ dist: d, id })
    match pq.peek() {
      Some(top) => tau_ref.val = top.dist
      None => ()
    }
  }
}

/// Tail-call explicit-continuation VP-tree k-NN search.
fn search_knn_tail(
  stack : Array[VPNode],
  query : MetricPoint,
  metric : MetricFn,
  k : Int,
  pq : @priority_queue.PriorityQueue[KnnCand],
  tau_ref : Ref[Double],
  visited_ref : Ref[Int],
) -> Unit {
  let node = match stack.pop() {
    Some(n) => n
    None => return
  }
  visited_ref.val += 1
  match node {
    Empty => ()
    Leaf(items) =>
      for i = 0; i < items.length(); i = i + 1 {
        let p = items[i]
        let d = metric(query, p)
        consider_candidate(pq, k, tau_ref, d, p.id)
      }
    Internal(vp, mu, left, right) => {
      let d = metric(query, vp)
      consider_candidate(pq, k, tau_ref, d, vp.id)
      if d < mu {
        // Explore inside first (push outside first so inside is popped first)
        if d + tau_ref.val >= mu {
          stack.push(right)
        }
        if d - tau_ref.val <= mu {
          stack.push(left)
        }
      } else {
        // Explore outside first
        if d - tau_ref.val <= mu {
          stack.push(left)
        }
        if d + tau_ref.val >= mu {
          stack.push(right)
        }
      }
    }
  }
  search_knn_tail(stack, query, metric, k, pq, tau_ref, visited_ref)
}

pub fn VPTree::knn_search(
  self : VPTree,
  query : MetricPoint,
  k : Int,
) -> (Array[KnnCand], Int) {
  let pq : @priority_queue.PriorityQueue[KnnCand] = @priority_queue.from_array([],
  )
  let tau_ref : Ref[Double] = { val: 1.0e30 }
  let visited_ref : Ref[Int] = { val: 0 }
  let stack : Array[VPNode] = [self.root]
  search_knn_tail(stack, query, self.metric, k, pq, tau_ref, visited_ref)

  let res = pq.to_array()
  res.sort_by(fn(a, b) {
    if a.dist < b.dist {
      -1
    } else if a.dist > b.dist {
      1
    } else if a.id < b.id {
      -1
    } else if a.id > b.id {
      1
    } else {
      0
    }
  })
  (res, visited_ref.val)
}

pub fn VPTree::range_count(
  self : VPTree,
  query : MetricPoint,
  radius : Double,
) -> Int {
  let stack : Array[VPNode] = [self.root]
  let mut count = 0
  while stack.length() > 0 {
    let node = match stack.pop() {
      Some(n) => n
      None => break
    }
    match node {
      Empty => ()
      Leaf(items) =>
        for i = 0; i < items.length(); i = i + 1 {
          if (self.metric)(query, items[i]) <= radius {
            count += 1
          }
        }
      Internal(vp, mu, left, right) => {
        let d = (self.metric)(query, vp)
        if d <= radius {
          count += 1
        }
        if d - radius <= mu {
          stack.push(left)
        }
        if d + radius >= mu {
          stack.push(right)
        }
      }
    }
  }
  count
}
