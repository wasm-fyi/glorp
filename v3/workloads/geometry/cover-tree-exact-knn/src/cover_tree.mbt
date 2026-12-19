// Beygelzimer-Kakade-Langford Multi-Scale Cover Tree (ICML 2006)

pub struct CoverNode {
  pt : Point
  mut level : Int
  children : Array[CoverNode]
  mut max_dist : Double
}

pub struct CoverTree {
  mut root : CoverNode?
  mut size : Int
  mut min_level : Int
  mut max_level : Int
}

const MIN_SCALE : Int = -40
const MAX_SCALE : Int = 40

fn scale_radius(level : Int) -> Double {
  if level >= 0 {
    let mut r = 1.0
    for _i = 0; _i < level; _i = _i + 1 {
      r = r * 2.0
    }
    r
  } else {
    let mut r = 1.0
    for _i = 0; _i < -level; _i = _i + 1 {
      r = r * 0.5
    }
    r
  }
}

pub fn CoverTree::new() -> CoverTree {
  { root: None, size: 0, min_level: 0, max_level: 0 }
}

priv struct CandEntry {
  node : CoverNode
  dist : Double
}

// Recursive Beygelzimer insertion into level-compressed Cover Tree
// Returns true once `p` has been inserted into a parent at level >= i - 1
fn insert_rec(
  tree : CoverTree,
  p : Point,
  q_i : Array[CandEntry],
  level : Int,
) -> Bool {
  if level < MIN_SCALE {
    // Coincident point fallback: attach under closest node in q_i
    let mut best = q_i[0]
    for k = 1; k < q_i.length(); k = k + 1 {
      if q_i[k].dist < best.dist {
        best = q_i[k]
      }
    }
    let child_lvl = level - 1
    let new_node : CoverNode = {
      pt: p,
      level: child_lvl,
      children: Array(),
      max_dist: 0.0,
    }
    best.node.children.push(new_node)
    if child_lvl < tree.min_level {
      tree.min_level = child_lvl
    }
    return true
  }

  let r_i = scale_radius(level)

  // Q = all children of q in q_i at level (level - 1), plus self-copies of q_i
  let q_next_all : Array[CandEntry] = Array(capacity=q_i.length() * 2 + 4)
  let q_next_filtered : Array[CandEntry] = Array(capacity=q_i.length() * 2 + 4)
  let mut min_d = 1.0e300

  for k = 0; k < q_i.length(); k = k + 1 {
    let entry = q_i[k]
    // Self-child at level - 1
    q_next_all.push(entry)
    if entry.dist < min_d {
      min_d = entry.dist
    }
    if entry.dist <= r_i {
      q_next_filtered.push(entry)
    }
    let children = entry.node.children
    for c_idx = 0; c_idx < children.length(); c_idx = c_idx + 1 {
      let ch = children[c_idx]
      if ch.level == level - 1 {
        let d = p.dist(ch.pt)
        let ce : CandEntry = { node: ch, dist: d }
        q_next_all.push(ce)
        if d < min_d {
          min_d = d
        }
        if d <= r_i {
          q_next_filtered.push(ce)
        }
      }
    }
  }

  if min_d > r_i {
    return false
  }

  if insert_rec(tree, p, q_next_filtered, level - 1) {
    return true
  }

  // No lower level took p; check if any node in q_i can cover p at level (level - 1)
  let mut parent_entry : CandEntry? = None
  for k = 0; k < q_i.length(); k = k + 1 {
    let e = q_i[k]
    if e.dist <= r_i {
      match parent_entry {
        None => parent_entry = Some(e)
        Some(prev) =>
          if e.dist < prev.dist {
            parent_entry = Some(e)
          }
      }
    }
  }

  match parent_entry {
    Some(par) => {
      let child_lvl = level - 1
      let new_node : CoverNode = {
        pt: p,
        level: child_lvl,
        children: Array(),
        max_dist: 0.0,
      }
      par.node.children.push(new_node)
      if child_lvl < tree.min_level {
        tree.min_level = child_lvl
      }
      true
    }
    None => false
  }
}

pub fn CoverTree::insert(self : CoverTree, p : Point) -> Unit {
  match self.root {
    None => {
      self.root = Some({
        pt: p,
        level: 0,
        children: Array(),
        max_dist: 0.0,
      })
      self.size = 1
      self.min_level = 0
      self.max_level = 0
    }
    Some(r) => {
      let d = p.dist(r.pt)
      while d > scale_radius(r.level) && r.level < MAX_SCALE {
        r.level += 1
      }
      if r.level > self.max_level {
        self.max_level = r.level
      }
      let q_i : Array[CandEntry] = [{ node: r, dist: d }]
      let ok = insert_rec(self, p, q_i, r.level)
      if !ok {
        // Elevate root if needed (rare edge case if d == 2^{r.level})
        r.level += 1
        if r.level > self.max_level {
          self.max_level = r.level
        }
        let _ = insert_rec(self, p, [{ node: r, dist: d }], r.level)
      }
      self.size += 1
    }
  }
}

fn finalize_max_dist_rec(node : CoverNode, root_pt : Point) -> Double {
  let mut md = 0.0
  for i = 0; i < node.children.length(); i = i + 1 {
    let ch = node.children[i]
    let ch_md = finalize_max_dist_rec(ch, ch.pt)
    let d_to_ch = node.pt.dist(ch.pt) + ch_md
    if d_to_ch > md {
      md = d_to_ch
    }
  }
  let _ = root_pt
  node.max_dist = md
  md
}

pub fn CoverTree::finalize_bounds(self : CoverTree) -> Unit {
  match self.root {
    Some(r) => {
      let _ = finalize_max_dist_rec(r, r.pt)
    }
    None => ()
  }
}

// Priority queue item for top-k neighbor max-heap (ordered by largest distance first)
priv struct KnnCandidate {
  dist : Double
  id : Int
}

impl Eq for KnnCandidate with equal(self, other) {
  self.dist == other.dist && self.id == other.id
}

impl Compare for KnnCandidate with compare(self, other) {
  if self.dist < other.dist {
    -1
  } else if self.dist > other.dist {
    1
  } else if self.id < other.id {
    -1
  } else if self.id > other.id {
    1
  } else {
    0
  }
}

// Best-first search queue item (min-heap on lower-bound distance, so negate for max-heap)
priv struct SearchNode {
  lb : Double
  dist : Double
  node : CoverNode
}

impl Eq for SearchNode with equal(self, other) {
  self.lb == other.lb && self.node.pt.id == other.node.pt.id
}

impl Compare for SearchNode with compare(self, other) {
  // Reverse comparison so PriorityQueue pops SMALLEST lower bound first!
  if self.lb > other.lb {
    -1
  } else if self.lb < other.lb {
    1
  } else if self.dist > other.dist {
    -1
  } else if self.dist < other.dist {
    1
  } else {
    0
  }
}

pub struct KnnResult {
  id : Int
  dist : Double
}

pub fn CoverTree::knn(
  self : CoverTree,
  query : Point,
  k : Int,
) -> Array[KnnResult] {
  let out : Array[KnnResult] = Array()
  let root = match self.root {
    Some(r) => r
    None => return out
  }

  let best_pq : @priority_queue.PriorityQueue[KnnCandidate] = @priority_queue.new()
  let search_pq : @priority_queue.PriorityQueue[SearchNode] = @priority_queue.new()

  let d0 = query.dist(root.pt)
  let lb0 = if d0 > root.max_dist { d0 - root.max_dist } else { 0.0 }
  search_pq.push({ lb: lb0, dist: d0, node: root })

  while !search_pq.is_empty() {
    let cur = search_pq.pop().unwrap()
    if best_pq.length() >= k {
      let kth = best_pq.peek().unwrap().dist
      if cur.lb > kth {
        break
      }
    }

    // Insert cur.node.pt into top-k max-heap
    if best_pq.length() < k {
      best_pq.push({ dist: cur.dist, id: cur.node.pt.id })
    } else if cur.dist < best_pq.peek().unwrap().dist {
      let _ = best_pq.pop()
      best_pq.push({ dist: cur.dist, id: cur.node.pt.id })
    }

    let kth_now = if best_pq.length() >= k {
      best_pq.peek().unwrap().dist
    } else {
      1.0e300
    }

    let children = cur.node.children
    for i = 0; i < children.length(); i = i + 1 {
      let ch = children[i]
      let dc = query.dist(ch.pt)
      let lbc = if dc > ch.max_dist { dc - ch.max_dist } else { 0.0 }
      if lbc <= kth_now {
        search_pq.push({ lb: lbc, dist: dc, node: ch })
      }
    }
  }

  while !best_pq.is_empty() {
    let item = best_pq.pop().unwrap()
    out.push({ id: item.id, dist: item.dist })
  }
  // Reverse to ascending distance order
  let n = out.length()
  for i = 0; i < n / 2; i = i + 1 {
    let tmp = out[i]
    out[i] = out[n - 1 - i]
    out[n - 1 - i] = tmp
  }
  out
}
