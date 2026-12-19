// Suffix Tree queries: pattern search, occurrences, LRS, generalized LCS, distinct substrings, k-th suffix

fn match_pattern_node(tree : SuffixTree, pat : Array[Int]) -> STNode? {
  if pat.length() == 0 {
    return Some(tree.root)
  }
  let mut curr = tree.root
  let mut i = 0
  while i < pat.length() {
    match curr.find_child(pat[i]) {
      None => return None
      Some(child) => {
        let elen = child.edge_len()
        let mut j = 0
        while j < elen && i < pat.length() {
          if tree.text[child.start + j] != pat[i] {
            return None
          }
          i += 1
          j += 1
        }
        curr = child
      }
    }
  }
  Some(curr)
}

pub fn SuffixTree::count_occurrences(
  self : SuffixTree,
  pat : Array[Int],
) -> Int raise TreeQueryError {
  if pat.length() == 0 {
    raise EmptyPattern
  }
  match match_pattern_node(self, pat) {
    None => 0
    Some(node) => node.leaf_count
  }
}

fn collect_leaves(node : STNode, out : Array[Int]) -> Unit {
  if node.children.length() == 0 {
    if node.suffix_idx >= 0 {
      out.push(node.suffix_idx)
    }
    return
  }
  for i = 0; i < node.children.length(); i = i + 1 {
    collect_leaves(node.children[i].target, out)
  }
}

pub fn SuffixTree::locate_all(
  self : SuffixTree,
  pat : Array[Int],
) -> Array[Int] raise TreeQueryError {
  if pat.length() == 0 {
    raise EmptyPattern
  }
  let out : Array[Int] = Array()
  match match_pattern_node(self, pat) {
    None => out
    Some(node) => {
      collect_leaves(node, out)
      out.sort()
      out
    }
  }
}

// Longest Repeated Substring (deepest internal node with >= 2 leaves)
pub fn SuffixTree::longest_repeated_substring(self : SuffixTree) -> (Int, Int) {
  let best_depth : Ref[Int] = { val: 0 }
  let best_end : Ref[Int] = { val: 0 }
  fn dfs(node : STNode, depth : Int) -> Unit {
    if node.children.length() == 0 {
      return
    }
    if node.id != self.root.id && node.leaf_count >= 2 && depth > best_depth.val {
      best_depth.val = depth
      best_end.val = node.end_val()
    }
    for i = 0; i < node.children.length(); i = i + 1 {
      let c = node.children[i].target
      dfs(c, depth + c.edge_len())
    }
  }
  dfs(self.root, 0)
  let len = best_depth.val
  let start = best_end.val - len + 1
  (start, len)
}

// Longest Common Substring across all documents matching `target_mask`
pub fn SuffixTree::longest_common_substring(
  self : SuffixTree,
  target_mask : Int,
) -> (Int, Int) {
  let best_depth : Ref[Int] = { val: 0 }
  let best_end : Ref[Int] = { val: 0 }
  fn dfs(node : STNode, depth : Int) -> Unit {
    if node.children.length() == 0 {
      return
    }
    if node.id != self.root.id &&
      (node.doc_mask & target_mask) == target_mask &&
      depth > best_depth.val {
      best_depth.val = depth
      best_end.val = node.end_val()
    }
    for i = 0; i < node.children.length(); i = i + 1 {
      let c = node.children[i].target
      if (c.doc_mask & target_mask) == target_mask {
        dfs(c, depth + c.edge_len())
      }
    }
  }
  dfs(self.root, 0)
  let len = best_depth.val
  let start = if len > 0 { best_end.val - len + 1 } else { 0 }
  (start, len)
}

// Counts distinct non-empty substrings (excluding trailing sentinel)
pub fn SuffixTree::distinct_substrings(self : SuffixTree) -> Int64 {
  let total : Ref[Int64] = { val: 0L }
  let n = self.text.length()
  fn dfs(node : STNode) -> Unit {
    for i = 0; i < node.children.length(); i = i + 1 {
      let c = node.children[i].target
      let mut elen = c.edge_len()
      // Exclude trailing sentinel symbol on leaf edges reaching n - 1
      if c.children.length() == 0 && c.end_val() == n - 1 {
        elen -= 1
      }
      if elen > 0 {
        total.val += elen.to_int64()
      }
      dfs(c)
    }
  }
  dfs(self.root)
  total.val
}

// Returns the k-th (0-indexed) lexicographically smallest suffix index
pub fn SuffixTree::kth_lex_suffix(
  self : SuffixTree,
  k : Int,
) -> Int raise TreeQueryError {
  if k < 0 || k >= self.root.leaf_count {
    raise InvalidRank(k)
  }
  let mut rem = k
  let mut cur = self.root
  while cur.children.length() > 0 {
    let mut moved = false
    for i = 0; i < cur.children.length(); i = i + 1 {
      let child = cur.children[i].target
      if rem < child.leaf_count {
        cur = child
        moved = true
        break
      } else {
        rem -= child.leaf_count
      }
    }
    if !moved {
      raise InvalidRank(k)
    }
  }
  cur.suffix_idx
}
