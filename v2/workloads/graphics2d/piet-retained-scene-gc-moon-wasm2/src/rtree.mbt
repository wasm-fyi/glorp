priv struct RTreeLeaf {
  id : Int
  bounds : Rect
  digest : UInt64
}

priv enum RTreeNode {
  LeafBucket(Rect, Array[RTreeLeaf])
  BranchNode(Rect, Array[RTreeNode])
}

fn RTreeNode::bounds(self : RTreeNode) -> Rect {
  match self {
    LeafBucket(b, _) => b
    BranchNode(b, _) => b
  }
}

fn compute_leaf_bounds(items : Array[RTreeLeaf]) -> Rect {
  let mut acc = Rect::empty()
  for item in items {
    acc = acc.union(item.bounds)
  }
  acc
}

fn compute_child_bounds(nodes : Array[RTreeNode]) -> Rect {
  let mut acc = Rect::empty()
  for n in nodes {
    acc = acc.union(n.bounds())
  }
  acc
}

fn pick_seeds_leaves(items : Array[RTreeLeaf]) -> (Int, Int) {
  let mut best_waste = -1.0e18
  let mut s1 = 0
  let mut s2 = 1
  for i = 0; i < items.length(); i = i + 1 {
    for j = i + 1; j < items.length(); j = j + 1 {
      let u = items[i].bounds.union(items[j].bounds)
      let waste = u.area() - items[i].bounds.area() - items[j].bounds.area()
      if waste > best_waste {
        best_waste = waste
        s1 = i
        s2 = j
      }
    }
  }
  (s1, s2)
}

fn split_leaf_bucket(items : Array[RTreeLeaf]) -> (RTreeNode, RTreeNode) {
  let (s1, s2) = pick_seeds_leaves(items)
  let g1 : Array[RTreeLeaf] = [items[s1]]
  let g2 : Array[RTreeLeaf] = [items[s2]]
  let mut b1 = items[s1].bounds
  let mut b2 = items[s2].bounds
  for i = 0; i < items.length(); i = i + 1 {
    if i == s1 || i == s2 {
      continue
    }
    let cur = items[i]
    let e1 = b1.enlargement(cur.bounds)
    let e2 = b2.enlargement(cur.bounds)
    let go_first = if e1 < e2 {
      true
    } else if e2 < e1 {
      false
    } else if b1.area() < b2.area() {
      true
    } else if b2.area() < b1.area() {
      false
    } else {
      g1.length() <= g2.length()
    }
    if go_first {
      g1.push(cur)
      b1 = b1.union(cur.bounds)
    } else {
      g2.push(cur)
      b2 = b2.union(cur.bounds)
    }
  }
  (LeafBucket(b1, g1), LeafBucket(b2, g2))
}

fn split_branch_nodes(nodes : Array[RTreeNode]) -> (RTreeNode, RTreeNode) {
  let mut best_waste = -1.0e18
  let mut s1 = 0
  let mut s2 = 1
  for i = 0; i < nodes.length(); i = i + 1 {
    for j = i + 1; j < nodes.length(); j = j + 1 {
      let b_i = nodes[i].bounds()
      let b_j = nodes[j].bounds()
      let waste = b_i.union(b_j).area() - b_i.area() - b_j.area()
      if waste > best_waste {
        best_waste = waste
        s1 = i
        s2 = j
      }
    }
  }
  let g1 : Array[RTreeNode] = [nodes[s1]]
  let g2 : Array[RTreeNode] = [nodes[s2]]
  let mut b1 = nodes[s1].bounds()
  let mut b2 = nodes[s2].bounds()
  for i = 0; i < nodes.length(); i = i + 1 {
    if i == s1 || i == s2 {
      continue
    }
    let cur = nodes[i]
    let cb = cur.bounds()
    let e1 = b1.enlargement(cb)
    let e2 = b2.enlargement(cb)
    if e1 < e2 || (e1 == e2 && g1.length() <= g2.length()) {
      g1.push(cur)
      b1 = b1.union(cb)
    } else {
      g2.push(cur)
      b2 = b2.union(cb)
    }
  }
  (BranchNode(b1, g1), BranchNode(b2, g2))
}

fn rtree_insert_rec(node : RTreeNode, leaf : RTreeLeaf, max_cap : Int) -> (RTreeNode, RTreeNode?) {
  match node {
    LeafBucket(_, items) => {
      let next = items.copy()
      next.push(leaf)
      if next.length() <= max_cap {
        (LeafBucket(compute_leaf_bounds(next), next), None)
      } else {
        let (a, b) = split_leaf_bucket(next)
        (a, Some(b))
      }
    }
    BranchNode(_, children) => {
      let mut best_idx = 0
      let mut best_enl = 1.0e18
      let mut best_area = 1.0e18
      for i = 0; i < children.length(); i = i + 1 {
        let cb = children[i].bounds()
        let enl = cb.enlargement(leaf.bounds)
        let area = cb.area()
        if enl < best_enl || (enl == best_enl && area < best_area) {
          best_enl = enl
          best_area = area
          best_idx = i
        }
      }
      let next_children = children.copy()
      let (updated, maybe_split) = rtree_insert_rec(next_children[best_idx], leaf, max_cap)
      next_children[best_idx] = updated
      match maybe_split {
        Some(extra) => next_children.push(extra)
        None => ()
      }
      if next_children.length() <= max_cap {
        (BranchNode(compute_child_bounds(next_children), next_children), None)
      } else {
        let (a, b) = split_branch_nodes(next_children)
        (a, Some(b))
      }
    }
  }
}

priv struct RTree {
  root : RTreeNode
  by_id : @hashmap.HashMap[Int, RTreeLeaf]
}

fn RTree::build(leaves : Array[RTreeLeaf]) -> RTree {
  let mut root : RTreeNode = LeafBucket(Rect::empty(), [])
  let by_id : @hashmap.HashMap[Int, RTreeLeaf] = @hashmap.HashMap([])
  for leaf in leaves {
    by_id.set(leaf.id, leaf)
    let (n1, maybe_n2) = rtree_insert_rec(root, leaf, 6)
    root = match maybe_n2 {
      Some(n2) => BranchNode(n1.bounds().union(n2.bounds()), [n1, n2])
      None => n1
    }
  }
  { root, by_id }
}

fn rtree_query_rec(node : RTreeNode, region : Rect, out : Array[RTreeLeaf]) -> Unit {
  if !node.bounds().overlaps(region) {
    return
  }
  match node {
    LeafBucket(_, items) => {
      for it in items {
        if it.bounds.overlaps(region) {
          out.push(it)
        }
      }
    }
    BranchNode(_, children) => {
      for ch in children {
        rtree_query_rec(ch, region, out)
      }
    }
  }
}

fn RTree::query(self : RTree, region : Rect) -> Array[RTreeLeaf] {
  let out : Array[RTreeLeaf] = []
  rtree_query_rec(self.root, region, out)
  out
}

fn coalesce_dirty_rects(raw : Array[Rect], canvas_bounds : Rect) -> Array[Rect] {
  let clipped : Array[Rect] = []
  for r in raw {
    let c = r.intersect(canvas_bounds)
    if !c.is_empty() {
      // Snap to integer pixel boundaries
      clipped.push({
        x0: c.x0.floor(),
        y0: c.y0.floor(),
        x1: c.x1.ceil(),
        y1: c.y1.ceil(),
      })
    }
  }
  let mut merged = clipped
  let mut changed = true
  while changed {
    changed = false
    let next : Array[Rect] = []
    let used : Array[Bool] = Array::make(merged.length(), false)
    for i = 0; i < merged.length(); i = i + 1 {
      if used[i] {
        continue
      }
      let mut cur = merged[i]
      used[i] = true
      for j = i + 1; j < merged.length(); j = j + 1 {
        if used[j] {
          continue
        }
        let u = cur.union(merged[j])
        let waste = u.area() - cur.area() - merged[j].area()
        if cur.overlaps(merged[j]) || waste <= 240.0 {
          cur = u
          used[j] = true
          changed = true
        }
      }
      next.push(cur)
    }
    merged = next
  }
  merged
}
