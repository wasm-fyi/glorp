// Core WasmGC types for Ukkonen's O(n) online Suffix Tree

pub suberror TreeQueryError {
  EmptyPattern
  InvalidRank(Int)
}

pub enum EdgeEnd {
  Leaf(Ref[Int])
  Fixed(Int)
}

pub struct EdgeEntry {
  ch : Int
  mut target : STNode
}

pub struct STNode {
  id : Int
  start : Int
  end : EdgeEnd
  mut suffix_link : STNode?
  children : Array[EdgeEntry]
  mut suffix_idx : Int
  mut leaf_count : Int
  mut doc_mask : Int
}

pub struct ActivePoint {
  mut node : STNode
  mut edge : Int // index in text[] of active edge's first char, or -1
  mut length : Int
}

pub struct SuffixTree {
  text : Array[Int]
  root : STNode
  leaf_end : Ref[Int]
  mut remaining : Int
  active : ActivePoint
  mut next_id : Int
  doc_ends : Array[Int] // cumulative end indices of concatenated documents
}

pub fn STNode::new(
  id : Int,
  start : Int,
  end : EdgeEnd,
  suffix_link : STNode?,
) -> STNode {
  {
    id,
    start,
    end,
    suffix_link,
    children: Array(),
    suffix_idx: -1,
    leaf_count: 0,
    doc_mask: 0,
  }
}

pub fn STNode::edge_len(self : STNode) -> Int {
  if self.start < 0 {
    return 0
  }
  match self.end {
    Leaf(r) => r.val - self.start + 1
    Fixed(e) => e - self.start + 1
  }
}

pub fn STNode::end_val(self : STNode) -> Int {
  match self.end {
    Leaf(r) => r.val
    Fixed(e) => e
  }
}

pub fn STNode::find_child(self : STNode, ch : Int) -> STNode? {
  // Binary search on sorted children by character code
  let mut lo = 0
  let mut hi = self.children.length()
  while lo < hi {
    let mid = (lo + hi) >> 1
    let c = self.children[mid].ch
    if c == ch {
      return Some(self.children[mid].target)
    } else if c < ch {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  None
}

pub fn STNode::set_child(self : STNode, ch : Int, target : STNode) -> Unit {
  let mut lo = 0
  let mut hi = self.children.length()
  while lo < hi {
    let mid = (lo + hi) >> 1
    let c = self.children[mid].ch
    if c == ch {
      self.children[mid].target = target
      return
    } else if c < ch {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  // Insert in sorted position `lo`
  self.children.push({ ch, target })
  let mut i = self.children.length() - 1
  while i > lo {
    self.children[i] = self.children[i - 1]
    i -= 1
  }
  self.children[lo] = { ch, target }
}
