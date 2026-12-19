// Grossi-Ottaviano Dynamic Wavelet Trie over variable-length binary strings on WasmGC

pub suberror WaveletTrieError {
  IndexOutOfBounds(Int)
}

pub struct WTNode {
  mut alpha : BitString
  stop_bv : DynBitVec   // 1 if string terminates at end of alpha, 0 if it branches
  branch_bv : DynBitVec // for non-stopping strings: next bit (0 -> left, 1 -> right)
  mut left : WTNode?
  mut right : WTNode?
  mut count : Int
}

pub struct WaveletTrie {
  mut root : WTNode?
  mut total_strings : Int
}

pub fn WaveletTrie::new() -> WaveletTrie {
  { root: None, total_strings: 0 }
}

fn WTNode::new_leaf(s : BitString) -> WTNode {
  let stop_bv = DynBitVec::new()
  stop_bv.push(1)
  {
    alpha: s,
    stop_bv,
    branch_bv: DynBitVec::new(),
    left: None,
    right: None,
    count: 1,
  }
}

fn append_node(node : WTNode, s : BitString, offset : Int) -> WTNode {
  let rem_len = s.len() - offset
  let a_len = node.alpha.len()
  let limit = if rem_len < a_len { rem_len } else { a_len }
  let mut l = 0
  while l < limit && node.alpha.get(l) == s.get(offset + l) {
    l += 1
  }

  if l < a_len {
    // Split `node.alpha` at `l`!
    let common = node.alpha.slice(0, l)
    let old_bit = node.alpha.get(l)
    node.alpha = node.alpha.slice(l + 1, a_len)

    let old_n = node.count
    let p_stop = if rem_len == l {
      let bv = DynBitVec::from_repeat(0, old_n)
      bv.push(1)
      bv
    } else {
      DynBitVec::from_repeat(0, old_n + 1)
    }
    let p_branch = DynBitVec::from_repeat(old_bit, old_n)

    let mut left_child : WTNode? = None
    let mut right_child : WTNode? = None
    if old_bit == 0 {
      left_child = Some(node)
    } else {
      right_child = Some(node)
    }

    if rem_len > l {
      let new_bit = s.get(offset + l)
      p_branch.push(new_bit)
      let new_leaf = WTNode::new_leaf(s.slice(offset + l + 1, s.len()))
      if new_bit == 0 {
        left_child = Some(new_leaf)
      } else {
        right_child = Some(new_leaf)
      }
    }

    return {
      alpha: common,
      stop_bv: p_stop,
      branch_bv: p_branch,
      left: left_child,
      right: right_child,
      count: old_n + 1,
    }
  }

  // `l == a_len`: `node.alpha` is a prefix of `s[offset..]`
  node.count += 1
  if rem_len == a_len {
    node.stop_bv.push(1)
    return node
  }

  node.stop_bv.push(0)
  let b = s.get(offset + a_len)
  node.branch_bv.push(b)
  if b == 0 {
    match node.left {
      None => node.left = Some(WTNode::new_leaf(s.slice(offset + a_len + 1, s.len())))
      Some(lc) => node.left = Some(append_node(lc, s, offset + a_len + 1))
    }
  } else {
    match node.right {
      None => node.right = Some(WTNode::new_leaf(s.slice(offset + a_len + 1, s.len())))
      Some(rc) => node.right = Some(append_node(rc, s, offset + a_len + 1))
    }
  }
  node
}

pub fn WaveletTrie::append(self : WaveletTrie, s : BitString) -> Unit {
  self.total_strings += 1
  match self.root {
    None => self.root = Some(WTNode::new_leaf(s))
    Some(r) => self.root = Some(append_node(r, s, 0))
  }
}

pub fn WaveletTrie::access(
  self : WaveletTrie,
  idx : Int,
) -> BitString raise WaveletTrieError {
  if idx < 0 || idx >= self.total_strings {
    raise IndexOutOfBounds(idx)
  }
  let out : Array[Int] = Array()
  let mut cur = self.root
  let mut pos = idx
  while true {
    match cur {
      None => break
      Some(n) => {
        for i = 0; i < n.alpha.len(); i = i + 1 {
          out.push(n.alpha.get(i))
        }
        if n.stop_bv.get(pos) == 1 {
          break
        }
        let j = n.stop_bv.rank0(pos)
        let b = n.branch_bv.get(j)
        out.push(b)
        if b == 0 {
          pos = n.branch_bv.rank0(j)
          cur = n.left
        } else {
          pos = n.branch_bv.rank1(j)
          cur = n.right
        }
      }
    }
  }
  BitString::from_array(out)
}

// Counts strings in [0, pos) starting with prefix `p`
pub fn WaveletTrie::rank_prefix(
  self : WaveletTrie,
  p : BitString,
  pos : Int,
) -> Int {
  let mut cur = self.root
  let mut rpos = if pos < 0 { 0 } else if pos > self.total_strings { self.total_strings } else { pos }
  let mut off = 0
  while rpos > 0 {
    match cur {
      None => return 0
      Some(n) => {
        let a_len = n.alpha.len()
        let p_rem = p.len() - off
        let lim = if p_rem < a_len { p_rem } else { a_len }
        for i = 0; i < lim; i = i + 1 {
          if p.get(off + i) != n.alpha.get(i) {
            return 0
          }
        }
        if p_rem <= a_len {
          return rpos
        }
        let cpos = n.stop_bv.rank0(rpos)
        if cpos == 0 {
          return 0
        }
        let b = p.get(off + a_len)
        off += a_len + 1
        if b == 0 {
          rpos = n.branch_bv.rank0(cpos)
          cur = n.left
        } else {
          rpos = n.branch_bv.rank1(cpos)
          cur = n.right
        }
      }
    }
  }
  0
}

// Counts exact occurrences of `s` in [0, pos)
pub fn WaveletTrie::rank_exact(
  self : WaveletTrie,
  s : BitString,
  pos : Int,
) -> Int {
  let mut cur = self.root
  let mut rpos = if pos < 0 { 0 } else if pos > self.total_strings { self.total_strings } else { pos }
  let mut off = 0
  while rpos > 0 {
    match cur {
      None => return 0
      Some(n) => {
        let a_len = n.alpha.len()
        let s_rem = s.len() - off
        if s_rem < a_len {
          return 0
        }
        for i = 0; i < a_len; i = i + 1 {
          if s.get(off + i) != n.alpha.get(i) {
            return 0
          }
        }
        if s_rem == a_len {
          return n.stop_bv.rank1(rpos)
        }
        let cpos = n.stop_bv.rank0(rpos)
        if cpos == 0 {
          return 0
        }
        let b = s.get(off + a_len)
        off += a_len + 1
        if b == 0 {
          rpos = n.branch_bv.rank0(cpos)
          cur = n.left
        } else {
          rpos = n.branch_bv.rank1(cpos)
          cur = n.right
        }
      }
    }
  }
  0
}

fn select_prefix_rec(
  node : WTNode?,
  p : BitString,
  off : Int,
  k : Int,
  total : Int,
) -> Int {
  match node {
    None => total
    Some(n) => {
      let a_len = n.alpha.len()
      let p_rem = p.len() - off
      let lim = if p_rem < a_len { p_rem } else { a_len }
      for i = 0; i < lim; i = i + 1 {
        if p.get(off + i) != n.alpha.get(i) {
          return total
        }
      }
      if p_rem <= a_len {
        return if k < n.count { k } else { total }
      }
      let b = p.get(off + a_len)
      let child = if b == 0 { n.left } else { n.right }
      let child_cnt = match child {
        None => 0
        Some(c) => c.count
      }
      let local_k = select_prefix_rec(child, p, off + a_len + 1, k, child_cnt)
      if local_k >= child_cnt {
        return total
      }
      let j = if b == 0 {
        n.branch_bv.select0(local_k)
      } else {
        n.branch_bv.select1(local_k)
      }
      n.stop_bv.select0(j)
    }
  }
}

// Returns 0-based index of the k-th string having prefix `p`
pub fn WaveletTrie::select_prefix(
  self : WaveletTrie,
  p : BitString,
  k : Int,
) -> Int {
  if k < 0 {
    return self.total_strings
  }
  select_prefix_rec(self.root, p, 0, k, self.total_strings)
}
