pub struct CritNode {
  mut child0 : Node
  mut child1 : Node
  byte_idx : Int
  other_bits : Int
}

pub enum Node {
  Empty
  Leaf(Bytes, Int)
  Internal(CritNode)
}

pub struct CritBitTree {
  mut root : Node
  mut count : Int
}

pub fn CritBitTree::new() -> CritBitTree {
  { root: Empty, count: 0 }
}

fn get_byte(b : Bytes, idx : Int) -> Int {
  if idx < b.length() {
    b[idx].to_int()
  } else {
    0
  }
}

fn branch_dir(b : Bytes, byte_idx : Int, other_bits : Int) -> Int {
  let c = get_byte(b, byte_idx)
  (1 + (other_bits | c)) >> 8
}

fn bytes_eq(a : Bytes, b : Bytes) -> Bool {
  if a.length() != b.length() {
    return false
  }
  let mut i = 0
  while i < a.length() {
    if a[i] != b[i] {
      return false
    }
    i = i + 1
  }
  true
}

fn has_prefix(key : Bytes, prefix : Bytes) -> Bool {
  if key.length() < prefix.length() {
    return false
  }
  let mut i = 0
  while i < prefix.length() {
    if key[i] != prefix[i] {
      return false
    }
    i = i + 1
  }
  true
}

fn find_best_leaf(node : Node, key : Bytes) -> (Bytes, Int)? {
  let mut cur = node
  while true {
    match cur {
      Empty => return None
      Leaf(k, v) => return Some((k, v))
      Internal(cn) => {
        let dir = branch_dir(key, cn.byte_idx, cn.other_bits)
        cur = if dir == 0 { cn.child0 } else { cn.child1 }
      }
    }
  }
  None
}

pub fn CritBitTree::lookup(self : CritBitTree, key : Bytes) -> Int? {
  match find_best_leaf(self.root, key) {
    Some((k, v)) => if bytes_eq(k, key) { Some(v) } else { None }
    None => None
  }
}

fn first_diff_bit(a : Bytes, b : Bytes) -> (Int, Int)? {
  let max_len = if a.length() > b.length() { a.length() } else { b.length() }
  let mut i = 0
  while i <= max_len {
    let ba = get_byte(a, i)
    let bb = get_byte(b, i)
    if ba != bb {
      let mut x = ba ^ bb
      x = x | (x >> 1)
      x = x | (x >> 2)
      x = x | (x >> 4)
      let high_bit = (x & ((x >> 1) ^ 0xFF))
      let other_bits = 0xFF ^ high_bit
      return Some((i, other_bits))
    }
    i = i + 1
  }
  None
}

pub fn CritBitTree::insert(self : CritBitTree, key : Bytes, val : Int) -> Bool {
  match self.root {
    Empty => {
      self.root = Leaf(key, val)
      self.count = self.count + 1
      return true
    }
    _ => ()
  }
  let (leaf_key, _) = match find_best_leaf(self.root, key) {
    Some(pair) => pair
    None => return false
  }
  let (new_byte, new_other_bits) = match first_diff_bit(key, leaf_key) {
    Some(diff) => diff
    None => {
      // Exact key match: update value in place by rebuilding leaf link
      self.update_existing(key, val)
      return false
    }
  }
  let new_dir = branch_dir(key, new_byte, new_other_bits)
  let new_leaf = Leaf(key, val)
  let mut parent : CritNode? = None
  let mut parent_dir = 0
  let mut cur = self.root
  while true {
    match cur {
      Leaf(_, _) | Empty => break
      Internal(cn) => {
        if cn.byte_idx > new_byte {
          break
        }
        if cn.byte_idx == new_byte && cn.other_bits > new_other_bits {
          break
        }
        let dir = branch_dir(key, cn.byte_idx, cn.other_bits)
        parent = Some(cn)
        parent_dir = dir
        cur = if dir == 0 { cn.child0 } else { cn.child1 }
      }
    }
  }
  let new_internal = if new_dir == 0 {
    Internal({
      child0: new_leaf,
      child1: cur,
      byte_idx: new_byte,
      other_bits: new_other_bits,
    })
  } else {
    Internal({
      child0: cur,
      child1: new_leaf,
      byte_idx: new_byte,
      other_bits: new_other_bits,
    })
  }
  match parent {
    None => self.root = new_internal
    Some(p) =>
      if parent_dir == 0 {
        p.child0 = new_internal
      } else {
        p.child1 = new_internal
      }
  }
  self.count = self.count + 1
  true
}

fn CritBitTree::update_existing(self : CritBitTree, key : Bytes, val : Int) -> Unit {
  let mut parent : CritNode? = None
  let mut parent_dir = 0
  let mut cur = self.root
  while true {
    match cur {
      Empty => return
      Leaf(k, _) => {
        if bytes_eq(k, key) {
          let updated = Leaf(key, val)
          match parent {
            None => self.root = updated
            Some(p) =>
              if parent_dir == 0 {
                p.child0 = updated
              } else {
                p.child1 = updated
              }
          }
        }
        return
      }
      Internal(cn) => {
        let dir = branch_dir(key, cn.byte_idx, cn.other_bits)
        parent = Some(cn)
        parent_dir = dir
        cur = if dir == 0 { cn.child0 } else { cn.child1 }
      }
    }
  }
}

pub fn CritBitTree::delete(self : CritBitTree, key : Bytes) -> Bool {
  let mut grand : CritNode? = None
  let mut grand_dir = 0
  let mut parent : CritNode? = None
  let mut parent_dir = 0
  let mut cur = self.root
  while true {
    match cur {
      Empty => return false
      Leaf(k, _) => {
        if !bytes_eq(k, key) {
          return false
        }
        match parent {
          None => {
            self.root = Empty
            self.count = self.count - 1
            return true
          }
          Some(p) => {
            let sibling = if parent_dir == 0 { p.child1 } else { p.child0 }
            match grand {
              None => self.root = sibling
              Some(g) =>
                if grand_dir == 0 {
                  g.child0 = sibling
                } else {
                  g.child1 = sibling
                }
            }
            self.count = self.count - 1
            return true
          }
        }
      }
      Internal(cn) => {
        grand = parent
        grand_dir = parent_dir
        let dir = branch_dir(key, cn.byte_idx, cn.other_bits)
        parent = Some(cn)
        parent_dir = dir
        cur = if dir == 0 { cn.child0 } else { cn.child1 }
      }
    }
  }
  false
}

pub fn CritBitTree::all_prefixed(
  self : CritBitTree,
  prefix : Bytes,
) -> Array[(Bytes, Int)] {
  let out : Array[(Bytes, Int)] = []
  let mut cur = self.root
  let mut top = self.root
  let plen = prefix.length()
  while true {
    match cur {
      Empty => return out
      Leaf(k, v) => {
        if has_prefix(k, prefix) {
          out.push((k, v))
        }
        return out
      }
      Internal(cn) => {
        if cn.byte_idx < plen {
          let dir = branch_dir(prefix, cn.byte_idx, cn.other_bits)
          cur = if dir == 0 { cn.child0 } else { cn.child1 }
          top = cur
        } else {
          break
        }
      }
    }
  }
  // Check top subtree validity with one sample leaf first
  match find_best_leaf(top, prefix) {
    None => return out
    Some((k, _)) => if !has_prefix(k, prefix) { return out }
  }
  // Iterative lexicographical DFS using core Deque as stack
  let stack : @deque.Deque[Node] = @deque.Deque([])
  stack.push_back(top)
  while !stack.is_empty() {
    match stack.pop_back() {
      None => break
      Some(Empty) => ()
      Some(Leaf(k, v)) =>
        if has_prefix(k, prefix) {
          out.push((k, v))
        }
      Some(Internal(cn)) => {
        stack.push_back(cn.child1)
        stack.push_back(cn.child0)
      }
    }
  }
  out
}
