pub struct RLeafItem {
  id : Int
  bbox : Box3
}

pub enum RChild {
  LeafItem(RLeafItem)
  SubNode(RNode)
}

pub struct RNode {
  is_leaf : Bool
  level : Int
  mut bbox : Box3
  items : Array[RChild]
}

fn RNode::recompute_bbox(self : RNode) -> Unit {
  if self.items.length() == 0 {
    self.bbox = Box3::empty()
    return
  }
  let mut acc = child_bbox(self.items[0])
  for i = 1; i < self.items.length(); i = i + 1 {
    acc = acc.union(child_bbox(self.items[i]))
  }
  self.bbox = acc
}

fn child_bbox(c : RChild) -> Box3 {
  match c {
    LeafItem(it) => it.bbox
    SubNode(n) => n.bbox
  }
}

pub struct RTree {
  mut root : RNode
  min_entries : Int
  max_entries : Int
}

pub fn RTree::new(min_entries : Int, max_entries : Int) -> RTree {
  {
    root: { is_leaf: true, level: 0, bbox: Box3::empty(), items: [] },
    min_entries,
    max_entries,
  }
}

/// Guttman Quadratic Split (1984): PickSeeds + PickNext
fn quadratic_split(
  node : RNode,
  min_entries : Int,
) -> (RNode, RNode) {
  let all = node.items
  let n = all.length()

  // PickSeeds: maximize dead space d = vol(union(i, j)) - vol(i) - vol(j)
  let mut seed_a = 0
  let mut seed_b = 1
  let mut worst_d = -1.0e30
  for i = 0; i < n; i = i + 1 {
    let bi = child_bbox(all[i])
    let vi = bi.volume()
    for j = i + 1; j < n; j = j + 1 {
      let bj = child_bbox(all[j])
      let d = bi.union(bj).volume() - vi - bj.volume()
      if d > worst_d {
        worst_d = d
        seed_a = i
        seed_b = j
      }
    }
  }

  let g1 : Array[RChild] = [all[seed_a]]
  let g2 : Array[RChild] = [all[seed_b]]
  let mut box1 = child_bbox(all[seed_a])
  let mut box2 = child_bbox(all[seed_b])

  let used : Array[Bool] = Array::make(n, false)
  used[seed_a] = true
  used[seed_b] = true
  let mut remaining = n - 2

  while remaining > 0 {
    // Respect minimum fill invariant m
    if g1.length() + remaining == min_entries {
      for i = 0; i < n; i = i + 1 {
        if !used[i] {
          used[i] = true
          g1.push(all[i])
          box1 = box1.union(child_bbox(all[i]))
        }
      }
      break
    }
    if g2.length() + remaining == min_entries {
      for i = 0; i < n; i = i + 1 {
        if !used[i] {
          used[i] = true
          g2.push(all[i])
          box2 = box2.union(child_bbox(all[i]))
        }
      }
      break
    }

    // PickNext: maximize |d1 - d2|
    let mut best_idx = -1
    let mut best_diff = -1.0
    let mut best_d1 = 0.0
    let mut best_d2 = 0.0
    for i = 0; i < n; i = i + 1 {
      if used[i] {
        continue
      }
      let b = child_bbox(all[i])
      let d1 = box1.enlargement(b)
      let d2 = box2.enlargement(b)
      let diff = (d1 - d2).abs()
      if diff > best_diff {
        best_diff = diff
        best_idx = i
        best_d1 = d1
        best_d2 = d2
      }
    }

    used[best_idx] = true
    remaining = remaining - 1
    let chosen = all[best_idx]
    let cb = child_bbox(chosen)

    let assign_to_1 = if (best_d1 - best_d2).abs() > 1.0e-12 {
      best_d1 < best_d2
    } else {
      let v1 = box1.volume()
      let v2 = box2.volume()
      if (v1 - v2).abs() > 1.0e-12 {
        v1 < v2
      } else {
        g1.length() <= g2.length()
      }
    }
    if assign_to_1 {
      g1.push(chosen)
      box1 = box1.union(cb)
    } else {
      g2.push(chosen)
      box2 = box2.union(cb)
    }
  }

  let n1 : RNode = {
    is_leaf: node.is_leaf,
    level: node.level,
    bbox: box1,
    items: g1,
  }
  let n2 : RNode = {
    is_leaf: node.is_leaf,
    level: node.level,
    bbox: box2,
    items: g2,
  }
  (n1, n2)
}

fn choose_subtree(node : RNode, target : Box3) -> Int {
  let mut best_i = 0
  let mut best_enl = 1.0e30
  let mut best_vol = 1.0e30
  for i = 0; i < node.items.length(); i = i + 1 {
    let b = child_bbox(node.items[i])
    let enl = b.enlargement(target)
    let vol = b.volume()
    if enl < best_enl - 1.0e-12 ||
      ((enl - best_enl).abs() <= 1.0e-12 && vol < best_vol) {
      best_enl = enl
      best_vol = vol
      best_i = i
    }
  }
  best_i
}

fn insert_at_level(
  node : RNode,
  entry : RChild,
  target_level : Int,
  min_entries : Int,
  max_entries : Int,
) -> (RNode, RNode?) {
  let eb = child_bbox(entry)
  if node.level == target_level {
    node.items.push(entry)
    node.bbox = if node.items.length() == 1 { eb } else { node.bbox.union(eb) }
    if node.items.length() > max_entries {
      let (a, b) = quadratic_split(node, min_entries)
      return (a, Some(b))
    }
    return (node, None)
  }

  let idx = choose_subtree(node, eb)
  let child = match node.items[idx] {
    SubNode(c) => c
    LeafItem(_) => abort("invalid leaf item above target level")
  }
  let (c1, maybe_c2) = insert_at_level(
    child, entry, target_level, min_entries, max_entries,
  )
  node.items[idx] = SubNode(c1)
  match maybe_c2 {
    None => {
      node.recompute_bbox()
      (node, None)
    }
    Some(c2) => {
      node.items.push(SubNode(c2))
      if node.items.length() > max_entries {
        let (a, b) = quadratic_split(node, min_entries)
        (a, Some(b))
      } else {
        node.recompute_bbox()
        (node, None)
      }
    }
  }
}

pub fn RTree::insert(self : RTree, id : Int, bbox : Box3) -> Unit {
  self.insert_entry(LeafItem({ id, bbox }), 0)
}

fn RTree::insert_entry(
  self : RTree,
  entry : RChild,
  target_level : Int,
) -> Unit {
  let (n1, maybe_n2) = insert_at_level(
    self.root,
    entry,
    target_level,
    self.min_entries,
    self.max_entries,
  )
  match maybe_n2 {
    None => self.root = n1
    Some(n2) => {
      let new_root : RNode = {
        is_leaf: false,
        level: n1.level + 1,
        bbox: n1.bbox.union(n2.bbox),
        items: [SubNode(n1), SubNode(n2)],
      }
      self.root = new_root
    }
  }
}

/// Delete by (id, bbox) + CondenseTree orphan reinsertion
fn delete_recursive(
  node : RNode,
  id : Int,
  bbox : Box3,
  min_entries : Int,
  orphans : Array[(RChild, Int)],
) -> Bool {
  if !node.bbox.intersects(bbox) {
    return false
  }
  if node.is_leaf {
    let mut found = -1
    for i = 0; i < node.items.length(); i = i + 1 {
      match node.items[i] {
        LeafItem(it) =>
          if it.id == id {
            found = i
            break
          }
        SubNode(_) => ()
      }
    }
    if found < 0 {
      return false
    }
    let last = node.items.length() - 1
    if found != last {
      node.items[found] = node.items[last]
    }
    ignore(node.items.pop())
    node.recompute_bbox()
    return true
  }

  for i = 0; i < node.items.length(); i = i + 1 {
    let child = match node.items[i] {
      SubNode(c) => c
      LeafItem(_) => continue
    }
    if delete_recursive(child, id, bbox, min_entries, orphans) {
      if child.items.length() < min_entries {
        // CondenseTree: remove underfull child and queue its entries for reinsertion
        for j = 0; j < child.items.length(); j = j + 1 {
          orphans.push((child.items[j], child.level))
        }
        let last = node.items.length() - 1
        if i != last {
          node.items[i] = node.items[last]
        }
        ignore(node.items.pop())
      }
      node.recompute_bbox()
      return true
    }
  }
  false
}

pub fn RTree::delete(self : RTree, id : Int, bbox : Box3) -> Bool {
  let orphans : Array[(RChild, Int)] = []
  let ok = delete_recursive(self.root, id, bbox, self.min_entries, orphans)
  if !ok {
    return false
  }
  // Reinsert eliminated nodes' entries at their respective tree levels
  for i = 0; i < orphans.length(); i = i + 1 {
    let (entry, lvl) = orphans[i]
    self.insert_entry(entry, lvl)
  }
  // Collapse root if internal root has single child
  while !self.root.is_leaf && self.root.items.length() == 1 {
    match self.root.items[0] {
      SubNode(only_child) => self.root = only_child
      LeafItem(_) => break
    }
  }
  true
}

pub fn RTree::query_overlap(self : RTree, rect : Box3) -> Array[Int] {
  let out : Array[Int] = []
  fn walk(node : RNode, rect : Box3, out : Array[Int]) -> Unit {
    if !node.bbox.intersects(rect) {
      return
    }
    for i = 0; i < node.items.length(); i = i + 1 {
      match node.items[i] {
        LeafItem(it) =>
          if it.bbox.intersects(rect) {
            out.push(it.id)
          }
        SubNode(child) => walk(child, rect, out)
      }
    }
  }
  walk(self.root, rect, out)
  out
}

priv struct KnnCandidate {
  dist_sq : Double
  is_leaf_item : Bool
  item_id : Int
  node : RNode?
}

impl Eq for KnnCandidate with equal(self, other) {
  self.dist_sq == other.dist_sq && self.item_id == other.item_id
}

impl Compare for KnnCandidate with compare(self, other) {
  // Max-heap by PriorityQueue -> invert comparison so smallest dist_sq pops first
  if self.dist_sq < other.dist_sq {
    1
  } else if self.dist_sq > other.dist_sq {
    -1
  } else if self.item_id < other.item_id {
    1
  } else if self.item_id > other.item_id {
    -1
  } else {
    0
  }
}

pub fn RTree::knn(
  self : RTree,
  px : Double,
  py : Double,
  pz : Double,
  k : Int,
) -> Array[Int] {
  let res : Array[Int] = []
  if self.root.items.length() == 0 || k <= 0 {
    return res
  }
  let pq : @priority_queue.PriorityQueue[KnnCandidate] = @priority_queue.PriorityQueue([])
  pq.push({
    dist_sq: self.root.bbox.min_dist_sq(px, py, pz),
    is_leaf_item: false,
    item_id: -1,
    node: Some(self.root),
  })

  while res.length() < k {
    match pq.pop() {
      None => break
      Some(top) =>
        if top.is_leaf_item {
          res.push(top.item_id)
        } else {
          match top.node {
            None => ()
            Some(n) =>
              for i = 0; i < n.items.length(); i = i + 1 {
                match n.items[i] {
                  LeafItem(it) =>
                    pq.push({
                      dist_sq: it.bbox.min_dist_sq(px, py, pz),
                      is_leaf_item: true,
                      item_id: it.id,
                      node: None,
                    })
                  SubNode(child) =>
                    pq.push({
                      dist_sq: child.bbox.min_dist_sq(px, py, pz),
                      is_leaf_item: false,
                      item_id: -1,
                      node: Some(child),
                    })
                }
              }
          }
        }
    }
  }
  res
}

pub fn RTree::stats(self : RTree) -> (Int, Int, Int) {
  fn walk(node : RNode) -> (Int, Int) {
    if node.is_leaf {
      (1, node.items.length())
    } else {
      let mut nodes = 1
      let mut items = 0
      for i = 0; i < node.items.length(); i = i + 1 {
        match node.items[i] {
          SubNode(c) => {
            let (cn, ci) = walk(c)
            nodes = nodes + cn
            items = items + ci
          }
          LeafItem(_) => items = items + 1
        }
      }
      (nodes, items)
    }
  }
  let (nodes, items) = walk(self.root)
  (nodes, items, self.root.level + 1)
}
