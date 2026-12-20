// ============================================================================
// Persistent RRB Slice (take/drop) & Relaxed Rebalancing Concatenation
// ============================================================================

fn normalize_root(root_opt : RrbNode?, shift_in : Int) -> (RrbNode?, Int) {
  let mut cur_opt = root_opt
  let mut s = shift_in
  while s > 0 {
    match cur_opt {
      Some(Balanced(c)) =>
        if c.length() == 1 {
          cur_opt = Some(c[0])
          s = s - BITS
        } else {
          break
        }
      Some(Relaxed(c, _)) =>
        if c.length() == 1 {
          cur_opt = Some(c[0])
          s = s - BITS
        } else {
          break
        }
      _ => break
    }
  }
  (cur_opt, s)
}

fn slice_u64(src : FixedArray[UInt64], lo : Int, hi : Int) -> FixedArray[UInt64] {
  let n = hi - lo
  if n <= 0 {
    return []
  }
  let out = FixedArray::make(n, 0UL)
  for i = 0; i < n; i = i + 1 {
    out[i] = src[lo + i]
  }
  out
}

fn node_take_prefix(node : RrbNode, shift : Int, count : Int) -> RrbNode {
  match node {
    Leaf(elems) => Leaf(slice_u64(elems, 0, count))
    Balanced(children) => {
      let full_sub = 1 << shift
      let last_slot = (count - 1) / full_sub
      let rem = count - last_slot * full_sub
      let next = FixedArray::make(last_slot + 1, children[0])
      for i = 0; i < last_slot; i = i + 1 {
        next[i] = children[i]
      }
      next[last_slot] = node_take_prefix(children[last_slot], shift - BITS, rem)
      make_internal_node(next, shift)
    }
    Relaxed(children, sizes) => {
      let last_slot = find_relaxed_slot(sizes, count - 1)
      let prev = if last_slot == 0 { 0 } else { sizes[last_slot - 1] }
      let rem = count - prev
      let next = FixedArray::make(last_slot + 1, children[0])
      for i = 0; i < last_slot; i = i + 1 {
        next[i] = children[i]
      }
      next[last_slot] = node_take_prefix(children[last_slot], shift - BITS, rem)
      make_internal_node(next, shift)
    }
  }
}

fn node_drop_prefix(node : RrbNode, shift : Int, drop_cnt : Int) -> RrbNode {
  if drop_cnt <= 0 {
    return node
  }
  match node {
    Leaf(elems) => Leaf(slice_u64(elems, drop_cnt, elems.length()))
    Balanced(children) => {
      let full_sub = 1 << shift
      let first_slot = drop_cnt / full_sub
      let rem = drop_cnt - first_slot * full_sub
      let n = children.length()
      let kept = n - first_slot
      let next = FixedArray::make(kept, children[first_slot])
      next[0] = node_drop_prefix(children[first_slot], shift - BITS, rem)
      for i = 1; i < kept; i = i + 1 {
        next[i] = children[first_slot + i]
      }
      make_internal_node(next, shift)
    }
    Relaxed(children, sizes) => {
      let first_slot = find_relaxed_slot(sizes, drop_cnt)
      let prev = if first_slot == 0 { 0 } else { sizes[first_slot - 1] }
      let rem = drop_cnt - prev
      let n = children.length()
      let kept = n - first_slot
      let next = FixedArray::make(kept, children[first_slot])
      next[0] = node_drop_prefix(children[first_slot], shift - BITS, rem)
      for i = 1; i < kept; i = i + 1 {
        next[i] = children[first_slot + i]
      }
      make_internal_node(next, shift)
    }
  }
}

fn extract_rightmost_leaf(
  node : RrbNode,
  shift : Int,
) -> (RrbNode?, FixedArray[UInt64]) {
  match node {
    Leaf(elems) => (None, elems)
    Balanced(children) | Relaxed(children, _) => {
      let n = children.length()
      let (new_last_opt, tail_arr) = extract_rightmost_leaf(
        children[n - 1],
        shift - BITS,
      )
      match new_last_opt {
        None =>
          if n == 1 {
            (None, tail_arr)
          } else {
            let next = FixedArray::make(n - 1, children[0])
            for i = 1; i < n - 1; i = i + 1 {
              next[i] = children[i]
            }
            (Some(make_internal_node(next, shift)), tail_arr)
          }
        Some(new_last) => {
          let next = clone_node_array(children)
          next[n - 1] = new_last
          (Some(make_internal_node(next, shift)), tail_arr)
        }
      }
    }
  }
}

fn rrb_take(v : RrbVector, n : Int) -> RrbVector {
  if n <= 0 {
    return rrb_empty()
  }
  if n >= v.len {
    return v
  }
  let toff = tail_offset(v)
  if n > toff {
    let nt = slice_u64(v.tail, 0, n - toff)
    return RrbVector::{ len: n, shift: v.shift, root: v.root, tail: nt }
  }
  match v.root {
    None => rrb_empty()
    Some(r) => {
      let trimmed = node_take_prefix(r, v.shift, n)
      let (root_wo_tail, new_tail) = extract_rightmost_leaf(trimmed, v.shift)
      let (norm_root, norm_shift) = normalize_root(root_wo_tail, v.shift)
      RrbVector::{ len: n, shift: norm_shift, root: norm_root, tail: new_tail }
    }
  }
}

fn rrb_drop(v : RrbVector, k : Int) -> RrbVector {
  if k <= 0 {
    return v
  }
  if k >= v.len {
    return rrb_empty()
  }
  let toff = tail_offset(v)
  if k >= toff {
    let nt = slice_u64(v.tail, k - toff, v.tail.length())
    return RrbVector::{ len: v.len - k, shift: 0, root: None, tail: nt }
  }
  match v.root {
    None => rrb_empty()
    Some(r) => {
      let dropped = node_drop_prefix(r, v.shift, k)
      let (norm_root, norm_shift) = normalize_root(Some(dropped), v.shift)
      RrbVector::{
        len: v.len - k,
        shift: norm_shift,
        root: norm_root,
        tail: v.tail,
      }
    }
  }
}

fn rrb_slice(
  v : RrbVector,
  lo : Int,
  hi : Int,
) -> RrbVector raise RrbError {
  if lo < 0 || hi > v.len || lo > hi {
    raise OutOfBounds(lo, hi)
  }
  if lo == hi {
    return rrb_empty()
  }
  let taken = rrb_take(v, hi)
  rrb_drop(taken, lo)
}

// Rebalance a concatenated list of sibling nodes at level `shift` (each child is at `shift - BITS` or Leaf when `shift == BITS`)
// Implements the Bagwell-Rompf-Stucki e_max = 2 invariant over node slots.
fn rebalance_nodes(
  left_children : FixedArray[RrbNode],
  mid_children : FixedArray[RrbNode],
  right_children : FixedArray[RrbNode],
  shift : Int,
) -> FixedArray[RrbNode] {
  let all : Array[RrbNode] = []
  for i = 0; i < left_children.length(); i = i + 1 {
    all.push(left_children[i])
  }
  for i = 0; i < mid_children.length(); i = i + 1 {
    all.push(mid_children[i])
  }
  for i = 0; i < right_children.length(); i = i + 1 {
    all.push(right_children[i])
  }

  let child_shift = shift - BITS
  let total_nodes = all.length()
  if total_nodes <= 1 {
    let out = FixedArray::make(total_nodes, all[0])
    return out
  }

  // Pack leaves or internal children cleanly when adjacent nodes are undersized (< BRANCH/2)
  let packed : Array[RrbNode] = []
  if child_shift == 0 {
    // Child level is Leaf(FixedArray[UInt64])
    let buf : Array[UInt64] = []
    for i = 0; i < total_nodes; i = i + 1 {
      match all[i] {
        Leaf(elems) =>
          if elems.length() == BRANCH && buf.length() == 0 {
            packed.push(all[i])
          } else {
            for j = 0; j < elems.length(); j = j + 1 {
              buf.push(elems[j])
              if buf.length() == BRANCH {
                let lf = FixedArray::make(BRANCH, 0UL)
                for k = 0; k < BRANCH; k = k + 1 {
                  lf[k] = buf[k]
                }
                packed.push(Leaf(lf))
                buf.clear()
              }
            }
          }
        _ => packed.push(all[i])
      }
    }
    if buf.length() > 0 {
      let rem = buf.length()
      let lf = FixedArray::make(rem, 0UL)
      for k = 0; k < rem; k = k + 1 {
        lf[k] = buf[k]
      }
      packed.push(Leaf(lf))
    }
  } else {
    // Child level is internal nodes: redistribute grandchildren to enforce e_max <= 2
    let gbuf : Array[RrbNode] = []
    for i = 0; i < total_nodes; i = i + 1 {
      let cs = node_children(all[i])
      if cs.length() >= BRANCH - 2 && gbuf.length() == 0 {
        packed.push(all[i])
      } else {
        for j = 0; j < cs.length(); j = j + 1 {
          gbuf.push(cs[j])
          if gbuf.length() == BRANCH {
            let arr = FixedArray::make(BRANCH, gbuf[0])
            for k = 1; k < BRANCH; k = k + 1 {
              arr[k] = gbuf[k]
            }
            packed.push(make_internal_node(arr, child_shift))
            gbuf.clear()
          }
        }
      }
    }
    if gbuf.length() > 0 {
      let rem = gbuf.length()
      let arr = FixedArray::make(rem, gbuf[0])
      for k = 1; k < rem; k = k + 1 {
        arr[k] = gbuf[k]
      }
      packed.push(make_internal_node(arr, child_shift))
    }
  }

  // Group packed nodes into 1 or 2 parent nodes of max fanout BRANCH=32
  let plen = packed.length()
  if plen <= BRANCH {
    let arr = FixedArray::make(plen, packed[0])
    for i = 1; i < plen; i = i + 1 {
      arr[i] = packed[i]
    }
    let res = FixedArray::make(1, make_internal_node(arr, shift))
    res
  } else {
    let arr1 = FixedArray::make(BRANCH, packed[0])
    for i = 1; i < BRANCH; i = i + 1 {
      arr1[i] = packed[i]
    }
    let rem = plen - BRANCH
    let arr2 = FixedArray::make(rem, packed[BRANCH])
    for i = 1; i < rem; i = i + 1 {
      arr2[i] = packed[BRANCH + i]
    }
    let res = FixedArray::make(2, make_internal_node(arr1, shift))
    res[1] = make_internal_node(arr2, shift)
    res
  }
}

fn slice_children(src : FixedArray[RrbNode], lo : Int, hi : Int) -> FixedArray[RrbNode] {
  let n = hi - lo
  if n <= 0 {
    return []
  }
  let out = FixedArray::make(n, src[lo])
  for i = 1; i < n; i = i + 1 {
    out[i] = src[lo + i]
  }
  out
}

fn concat_trees(
  left : RrbNode,
  lshift : Int,
  right : RrbNode,
  rshift : Int,
) -> (FixedArray[RrbNode], Int) {
  if lshift > rshift {
    let lc = node_children(left)
    let ln = lc.length()
    let (mid, _) = concat_trees(lc[ln - 1], lshift - BITS, right, rshift)
    let prefix = slice_children(lc, 0, ln - 1)
    let res = rebalance_nodes(prefix, mid, [], lshift)
    return (res, lshift)
  }

  if rshift > lshift {
    let rc = node_children(right)
    let rn = rc.length()
    let (mid, _) = concat_trees(left, lshift, rc[0], rshift - BITS)
    let suffix = slice_children(rc, 1, rn)
    let res = rebalance_nodes([], mid, suffix, rshift)
    return (res, rshift)
  }

  // Equal height
  if lshift == 0 {
    let merged = FixedArray::make(2, left)
    merged[1] = right
    let res = rebalance_nodes([], merged, [], BITS)
    return (res, BITS)
  }

  let lc = node_children(left)
  let rc = node_children(right)
  let ln = lc.length()
  let rn = rc.length()

  if lshift == BITS {
    let res = rebalance_nodes(lc, [], rc, BITS)
    return (res, BITS)
  }

  let (mid, _) = concat_trees(lc[ln - 1], lshift - BITS, rc[0], rshift - BITS)
  let prefix = slice_children(lc, 0, ln - 1)
  let suffix = slice_children(rc, 1, rn)
  let res = rebalance_nodes(prefix, mid, suffix, lshift)
  (res, lshift)
}

fn rrb_concat(left : RrbVector, right : RrbVector) -> RrbVector {
  if left.len == 0 {
    return right
  }
  if right.len == 0 {
    return left
  }

  // Fast O(1) small right-vector tail absorption
  if right.root is None && left.tail.length() + right.tail.length() <= BRANCH {
    let nl = left.tail.length()
    let nr = right.tail.length()
    let comb = FixedArray::make(nl + nr, 0UL)
    for i = 0; i < nl; i = i + 1 {
      comb[i] = left.tail[i]
    }
    for i = 0; i < nr; i = i + 1 {
      comb[nl + i] = right.tail[i]
    }
    return RrbVector::{
      len: left.len + right.len,
      shift: left.shift,
      root: left.root,
      tail: comb,
    }
  }

  // Flush left.tail into left.root so right.tail becomes the final tail
  let (ltree, lshift) = if left.tail.length() > 0 {
    push_tail_to_root(left.root, left.shift, Leaf(left.tail))
  } else {
    match left.root {
      Some(r) => (r, left.shift)
      None => return right
    }
  }

  match right.root {
    None =>
      // Right only had tail elements (right.tail): ltree is left, right.tail is tail!
      RrbVector::{
        len: left.len + right.len,
        shift: lshift,
        root: Some(ltree),
        tail: right.tail,
      }
    Some(rtree) => {
      let (roots, new_shift) = concat_trees(ltree, lshift, rtree, right.shift)
      let (final_root, final_shift) = if roots.length() == 1 {
        (roots[0], new_shift)
      } else {
        (make_internal_node(roots, new_shift + BITS), new_shift + BITS)
      }
      let (norm_r, norm_s) = normalize_root(Some(final_root), final_shift)
      RrbVector::{
        len: left.len + right.len,
        shift: norm_s,
        root: norm_r,
        tail: right.tail,
      }
    }
  }
}
