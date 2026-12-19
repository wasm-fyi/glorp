// ============================================================================
// Erin Catto Fat-Margin Dynamic AABB Tree (WasmGC Object Graph + SAH Rotations)
// ============================================================================

pub struct BvhNode {
  id : Int
  mut aabb : Aabb
  mut parent : BvhNode?
  mut left : BvhNode?
  mut right : BvhNode?
  mut height : Int
  body_id : Int
  mut moved : Bool
}

pub fn BvhNode::is_leaf(self : BvhNode) -> Bool {
  match self.left {
    None => true
    Some(_) => false
  }
}

pub struct BvhTree {
  mut root : BvhNode?
  mut next_id : Int
  mut leaf_count : Int
  mut rotation_count : Int
  mut reinsert_count : Int
  proxies : Array[BvhNode?]
  fat_margin : Double
  disp_mult : Double
}

pub fn BvhTree::new(fat_margin : Double, disp_mult : Double) -> BvhTree {
  {
    root: None,
    next_id: 0,
    leaf_count: 0,
    rotation_count: 0,
    reinsert_count: 0,
    proxies: [],
    fat_margin,
    disp_mult,
  }
}

fn BvhTree::alloc_node(self : BvhTree, aabb : Aabb, body_id : Int) -> BvhNode {
  let id = self.next_id
  self.next_id = id + 1
  {
    id,
    aabb,
    parent: None,
    left: None,
    right: None,
    height: 0,
    body_id,
    moved: true,
  }
}

pub fn BvhTree::create_proxy(
  self : BvhTree,
  tight_aabb : Aabb,
  body_id : Int,
) -> Int {
  let fat = tight_aabb.fatten(self.fat_margin, Vec3::new(0.0, 0.0, 0.0), 0.0)
  let leaf = self.alloc_node(fat, body_id)
  let proxy_id = self.proxies.length()
  self.proxies.push(Some(leaf))
  self.leaf_count = self.leaf_count + 1
  self.insert_leaf(leaf)
  proxy_id
}

pub fn BvhTree::destroy_proxy(self : BvhTree, proxy_id : Int) -> Unit {
  match self.proxies[proxy_id] {
    None => ()
    Some(leaf) => {
      self.remove_leaf(leaf)
      self.proxies[proxy_id] = None
      self.leaf_count = self.leaf_count - 1
    }
  }
}

pub fn BvhTree::get_fat_aabb(self : BvhTree, proxy_id : Int) -> Aabb {
  match self.proxies[proxy_id] {
    None => Aabb::new(Vec3::new(0.0, 0.0, 0.0), Vec3::new(0.0, 0.0, 0.0))
    Some(leaf) => leaf.aabb
  }
}

pub fn BvhTree::get_body_id(self : BvhTree, proxy_id : Int) -> Int {
  match self.proxies[proxy_id] {
    None => -1
    Some(leaf) => leaf.body_id
  }
}

pub fn BvhTree::move_proxy(
  self : BvhTree,
  proxy_id : Int,
  tight_aabb : Aabb,
  displacement : Vec3,
) -> Bool {
  let leaf = match self.proxies[proxy_id] {
    None => return false
    Some(n) => n
  }
  let fat = tight_aabb.fatten(self.fat_margin, displacement, self.disp_mult)
  if leaf.aabb.contains(tight_aabb) {
    // Check if fat AABB became vastly larger than tight + margin (shrink hysteresis)
    let huge = tight_aabb.fatten(
      self.fat_margin * 4.0,
      Vec3::new(0.0, 0.0, 0.0),
      0.0,
    )
    if huge.contains(leaf.aabb) {
      return false
    }
  }
  self.remove_leaf(leaf)
  leaf.aabb = fat
  leaf.moved = true
  self.reinsert_count = self.reinsert_count + 1
  self.insert_leaf(leaf)
  true
}

fn BvhTree::insert_leaf(self : BvhTree, leaf : BvhNode) -> Unit {
  match self.root {
    None => {
      leaf.parent = None
      self.root = Some(leaf)
      return
    }
    Some(r) => {
      // Find best sibling using SAH greedy descent with Box2D cost check
      let leaf_area = leaf.aabb.surface_area()
      let mut index = r
      while !index.is_leaf() {
        let left = match index.left {
          Some(c) => c
          None => break
        }
        let right = match index.right {
          Some(c) => c
          None => break
        }
        let area = index.aabb.surface_area()
        let combined_area = index.aabb.union(leaf.aabb).surface_area()
        let cost = 2.0 * combined_area
        let inheritance_cost = 2.0 * (combined_area - area)

        let cost_left = if left.is_leaf() {
          leaf.aabb.union(left.aabb).surface_area() + inheritance_cost
        } else {
          let old_area = left.aabb.surface_area()
          let new_area = leaf.aabb.union(left.aabb).surface_area()
          (new_area - old_area) + inheritance_cost
        }

        let cost_right = if right.is_leaf() {
          leaf.aabb.union(right.aabb).surface_area() + inheritance_cost
        } else {
          let old_area = right.aabb.surface_area()
          let new_area = leaf.aabb.union(right.aabb).surface_area()
          (new_area - old_area) + inheritance_cost
        }

        if cost < cost_left && cost < cost_right {
          break
        }
        if cost_left < cost_right {
          index = left
        } else {
          index = right
        }
      }
      let _ = leaf_area
      let sibling = index
      let old_parent = sibling.parent
      let new_parent = self.alloc_node(sibling.aabb.union(leaf.aabb), -1)
      new_parent.parent = old_parent
      new_parent.height = sibling.height + 1
      new_parent.left = Some(sibling)
      new_parent.right = Some(leaf)
      sibling.parent = Some(new_parent)
      leaf.parent = Some(new_parent)

      match old_parent {
        None => self.root = Some(new_parent)
        Some(op) =>
          match op.left {
            Some(l) if l.id == sibling.id => op.left = Some(new_parent)
            _ => op.right = Some(new_parent)
          }
      }

      self.fix_upwards(leaf.parent)
    }
  }
}

fn BvhTree::remove_leaf(self : BvhTree, leaf : BvhNode) -> Unit {
  match self.root {
    Some(r) if r.id == leaf.id => {
      self.root = None
      leaf.parent = None
      return
    }
    _ => ()
  }
  let parent = match leaf.parent {
    None => return
    Some(p) => p
  }
  let grand_parent = parent.parent
  let sibling = match parent.left {
    Some(l) if l.id == leaf.id =>
      match parent.right {
        Some(r) => r
        None => return
      }
    _ =>
      match parent.left {
        Some(l) => l
        None => return
      }
  }
  match grand_parent {
    None => {
      self.root = Some(sibling)
      sibling.parent = None
    }
    Some(gp) => {
      match gp.left {
        Some(l) if l.id == parent.id => gp.left = Some(sibling)
        _ => gp.right = Some(sibling)
      }
      sibling.parent = Some(gp)
      self.fix_upwards(grand_parent)
    }
  }
  leaf.parent = None
  parent.parent = None
  parent.left = None
  parent.right = None
}

fn BvhTree::fix_upwards(self : BvhTree, start : BvhNode?) -> Unit {
  let mut cur = start
  while true {
    match cur {
      None => break
      Some(node) => {
        let balanced = self.balance(node)
        let left = match balanced.left {
          Some(l) => l
          None => {
            cur = balanced.parent
            continue
          }
        }
        let right = match balanced.right {
          Some(r) => r
          None => {
            cur = balanced.parent
            continue
          }
        }
        balanced.height = 1 +
          (if left.height > right.height { left.height } else { right.height })
        balanced.aabb = left.aabb.union(right.aabb)
        cur = balanced.parent
      }
    }
  }
}

fn BvhTree::balance(self : BvhTree, i_a : BvhNode) -> BvhNode {
  if i_a.is_leaf() || i_a.height < 2 {
    return i_a
  }
  let i_b = match i_a.left {
    Some(n) => n
    None => return i_a
  }
  let i_c = match i_a.right {
    Some(n) => n
    None => return i_a
  }
  let balance = i_c.height - i_b.height
  // Rotate C up
  if balance > 1 {
    let i_f = match i_c.left {
      Some(n) => n
      None => return i_a
    }
    let i_g = match i_c.right {
      Some(n) => n
      None => return i_a
    }
    self.rotation_count = self.rotation_count + 1
    i_c.left = Some(i_a)
    i_c.parent = i_a.parent
    i_a.parent = Some(i_c)
    match i_c.parent {
      None => self.root = Some(i_c)
      Some(p) =>
        match p.left {
          Some(l) if l.id == i_a.id => p.left = Some(i_c)
          _ => p.right = Some(i_c)
        }
    }
    if i_f.height > i_g.height {
      i_c.right = Some(i_f)
      i_a.right = Some(i_g)
      i_g.parent = Some(i_a)
      i_a.aabb = i_b.aabb.union(i_g.aabb)
      i_c.aabb = i_a.aabb.union(i_f.aabb)
      i_a.height = 1 +
        (if i_b.height > i_g.height { i_b.height } else { i_g.height })
      i_c.height = 1 +
        (if i_a.height > i_f.height { i_a.height } else { i_f.height })
    } else {
      i_c.right = Some(i_g)
      i_a.right = Some(i_f)
      i_f.parent = Some(i_a)
      i_a.aabb = i_b.aabb.union(i_f.aabb)
      i_c.aabb = i_a.aabb.union(i_g.aabb)
      i_a.height = 1 +
        (if i_b.height > i_f.height { i_b.height } else { i_f.height })
      i_c.height = 1 +
        (if i_a.height > i_g.height { i_a.height } else { i_g.height })
    }
    return i_c
  }
  // Rotate B up
  if balance < -1 {
    let i_d = match i_b.left {
      Some(n) => n
      None => return i_a
    }
    let i_e = match i_b.right {
      Some(n) => n
      None => return i_a
    }
    self.rotation_count = self.rotation_count + 1
    i_b.left = Some(i_a)
    i_b.parent = i_a.parent
    i_a.parent = Some(i_b)
    match i_b.parent {
      None => self.root = Some(i_b)
      Some(p) =>
        match p.left {
          Some(l) if l.id == i_a.id => p.left = Some(i_b)
          _ => p.right = Some(i_b)
        }
    }
    if i_d.height > i_e.height {
      i_b.right = Some(i_d)
      i_a.left = Some(i_e)
      i_e.parent = Some(i_a)
      i_a.aabb = i_c.aabb.union(i_e.aabb)
      i_b.aabb = i_a.aabb.union(i_d.aabb)
      i_a.height = 1 +
        (if i_c.height > i_e.height { i_c.height } else { i_e.height })
      i_b.height = 1 +
        (if i_a.height > i_d.height { i_a.height } else { i_d.height })
    } else {
      i_b.right = Some(i_e)
      i_a.left = Some(i_d)
      i_d.parent = Some(i_a)
      i_a.aabb = i_c.aabb.union(i_d.aabb)
      i_b.aabb = i_a.aabb.union(i_e.aabb)
      i_a.height = 1 +
        (if i_c.height > i_d.height { i_c.height } else { i_d.height })
      i_b.height = 1 +
        (if i_a.height > i_e.height { i_a.height } else { i_e.height })
    }
    return i_b
  }
  i_a
}

pub fn BvhTree::query_aabb(
  self : BvhTree,
  query_box : Aabb,
  callback : (Int, Int) -> Bool,
) -> Unit {
  let root = match self.root {
    None => return
    Some(r) => r
  }
  let stack : @deque.Deque[BvhNode] = @deque.from_array([])
  stack.push_back(root)
  while !stack.is_empty() {
    let node = match stack.pop_back() {
      None => break
      Some(n) => n
    }
    if node.aabb.overlaps(query_box) {
      if node.is_leaf() {
        let proceed = callback(node.id, node.body_id)
        if !proceed {
          return
        }
      } else {
        match node.left {
          Some(l) => stack.push_back(l)
          None => ()
        }
        match node.right {
          Some(r) => stack.push_back(r)
          None => ()
        }
      }
    }
  }
}

pub fn BvhTree::raycast(
  self : BvhTree,
  orig : Vec3,
  dir : Vec3,
  max_t_in : Double,
  hit_cb : (Int, Double) -> Double,
) -> Int {
  let root = match self.root {
    None => return 0
    Some(r) => r
  }
  let inv_dir = Vec3::new(
    if dir.x == 0.0 { 1.0e12 } else { 1.0 / dir.x },
    if dir.y == 0.0 { 1.0e12 } else { 1.0 / dir.y },
    if dir.z == 0.0 { 1.0e12 } else { 1.0 / dir.z },
  )
  let mut max_t = max_t_in
  let mut hits = 0
  let stack : @deque.Deque[BvhNode] = @deque.from_array([])
  stack.push_back(root)
  while !stack.is_empty() {
    let node = match stack.pop_back() {
      None => break
      Some(n) => n
    }
    match node.aabb.ray_hit(orig, inv_dir, max_t) {
      None => ()
      Some(t) =>
        if node.is_leaf() {
          hits = hits + 1
          let next_max = hit_cb(node.body_id, t)
          if next_max < max_t {
            max_t = next_max
          }
          if max_t <= 0.0 {
            return hits
          }
        } else {
          match node.left {
            Some(l) => stack.push_back(l)
            None => ()
          }
          match node.right {
            Some(r) => stack.push_back(r)
            None => ()
          }
        }
    }
  }
  hits
}

pub fn BvhTree::area_ratio_and_height(self : BvhTree) -> (Int, Double, Int) {
  match self.root {
    None => (0, 0.0, 0)
    Some(r) => {
      let mut total_sa = 0.0
      let mut count = 0
      let stack : @deque.Deque[BvhNode] = @deque.from_array([])
      stack.push_back(r)
      while !stack.is_empty() {
        let node = match stack.pop_back() {
          None => break
          Some(n) => n
        }
        count = count + 1
        total_sa = total_sa + node.aabb.surface_area()
        match node.left {
          Some(l) => {
            if !node.aabb.contains(l.aabb) {
              abort("BVH containment invariant violated (left)")
            }
            stack.push_back(l)
          }
          None => ()
        }
        match node.right {
          Some(rr) => {
            if !node.aabb.contains(rr.aabb) {
              abort("BVH containment invariant violated (right)")
            }
            stack.push_back(rr)
          }
          None => ()
        }
      }
      (r.height, total_sa, count)
    }
  }
}
