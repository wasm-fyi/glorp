// ============================================================================
// Core Persistent RRB Operations: empty, get, set, push_back, fold_hash
// ============================================================================

fn rrb_empty() -> RrbVector {
  RrbVector::{ len: 0, shift: 0, root: None, tail: [] }
}

fn tail_offset(v : RrbVector) -> Int {
  v.len - v.tail.length()
}

fn find_relaxed_slot(sizes : FixedArray[Int], idx : Int) -> Int {
  let mut lo = 0
  let mut hi = sizes.length() - 1
  while lo < hi {
    let mid = lo + ((hi - lo) >> 1)
    if sizes[mid] <= idx {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  lo
}

fn node_get(node : RrbNode, shift : Int, idx : Int) -> UInt64 {
  match node {
    Leaf(elems) => elems[idx]
    Balanced(children) => {
      let slot = (idx >> shift) & MASK
      let sub_idx = idx & ((1 << shift) - 1)
      node_get(children[slot], shift - BITS, sub_idx)
    }
    Relaxed(children, sizes) => {
      let slot = find_relaxed_slot(sizes, idx)
      let prev = if slot == 0 { 0 } else { sizes[slot - 1] }
      node_get(children[slot], shift - BITS, idx - prev)
    }
  }
}

fn rrb_get(v : RrbVector, idx : Int) -> UInt64 raise RrbError {
  if idx < 0 || idx >= v.len {
    raise OutOfBounds(idx, v.len)
  }
  let toff = tail_offset(v)
  if idx >= toff {
    return v.tail[idx - toff]
  }
  match v.root {
    Some(r) => node_get(r, v.shift, idx)
    None => raise OutOfBounds(idx, v.len)
  }
}

fn clone_u64_array(src : FixedArray[UInt64]) -> FixedArray[UInt64] {
  let n = src.length()
  let out = FixedArray::make(n, 0UL)
  for i = 0; i < n; i = i + 1 {
    out[i] = src[i]
  }
  out
}

fn clone_node_array(src : FixedArray[RrbNode]) -> FixedArray[RrbNode] {
  let n = src.length()
  let out = FixedArray::make(n, src[0])
  for i = 1; i < n; i = i + 1 {
    out[i] = src[i]
  }
  out
}

fn node_set(node : RrbNode, shift : Int, idx : Int, val : UInt64) -> RrbNode {
  match node {
    Leaf(elems) => {
      let copy = clone_u64_array(elems)
      copy[idx] = val
      Leaf(copy)
    }
    Balanced(children) => {
      let slot = (idx >> shift) & MASK
      let sub_idx = idx & ((1 << shift) - 1)
      let copy = clone_node_array(children)
      copy[slot] = node_set(children[slot], shift - BITS, sub_idx, val)
      Balanced(copy)
    }
    Relaxed(children, sizes) => {
      let slot = find_relaxed_slot(sizes, idx)
      let prev = if slot == 0 { 0 } else { sizes[slot - 1] }
      let copy = clone_node_array(children)
      copy[slot] = node_set(children[slot], shift - BITS, idx - prev, val)
      Relaxed(copy, sizes)
    }
  }
}

fn rrb_set(
  v : RrbVector,
  idx : Int,
  val : UInt64,
) -> RrbVector raise RrbError {
  if idx < 0 || idx >= v.len {
    raise OutOfBounds(idx, v.len)
  }
  let toff = tail_offset(v)
  if idx >= toff {
    let new_tail = clone_u64_array(v.tail)
    new_tail[idx - toff] = val
    return RrbVector::{ len: v.len, shift: v.shift, root: v.root, tail: new_tail }
  }
  match v.root {
    Some(r) => {
      let new_root = node_set(r, v.shift, idx, val)
      RrbVector::{ len: v.len, shift: v.shift, root: Some(new_root), tail: v.tail }
    }
    None => raise OutOfBounds(idx, v.len)
  }
}

fn new_path_with_tail(shift : Int, leaf : RrbNode) -> RrbNode {
  if shift <= 0 {
    leaf
  } else {
    let child = new_path_with_tail(shift - BITS, leaf)
    let arr = FixedArray::make(1, child)
    make_internal_node(arr, shift)
  }
}

fn can_push_in_node(node : RrbNode, shift : Int) -> Bool {
  match node {
    Leaf(_) => false
    Balanced(children) => {
      if children.length() < BRANCH {
        true
      } else if shift > BITS {
        can_push_in_node(children[children.length() - 1], shift - BITS)
      } else {
        false
      }
    }
    Relaxed(children, _) => {
      if children.length() < BRANCH {
        true
      } else if shift > BITS {
        can_push_in_node(children[children.length() - 1], shift - BITS)
      } else {
        false
      }
    }
  }
}

fn push_tail_into_node(
  node : RrbNode,
  shift : Int,
  tail_leaf : RrbNode,
) -> RrbNode {
  if shift == BITS {
    let children = node_children(node)
    let n = children.length()
    let next = FixedArray::make(n + 1, tail_leaf)
    for i = 0; i < n; i = i + 1 {
      next[i] = children[i]
    }
    return make_internal_node(next, shift)
  }

  let children = node_children(node)
  let n = children.length()
  let last = children[n - 1]
  if can_push_in_node(last, shift - BITS) {
    let copy = clone_node_array(children)
    copy[n - 1] = push_tail_into_node(last, shift - BITS, tail_leaf)
    make_internal_node(copy, shift)
  } else {
    let new_branch = new_path_with_tail(shift - BITS, tail_leaf)
    let next = FixedArray::make(n + 1, new_branch)
    for i = 0; i < n; i = i + 1 {
      next[i] = children[i]
    }
    make_internal_node(next, shift)
  }
}

fn push_tail_to_root(
  root_opt : RrbNode?,
  shift : Int,
  tail_leaf : RrbNode,
) -> (RrbNode, Int) {
  match root_opt {
    None => (tail_leaf, 0)
    Some(r) =>
      if shift == 0 {
        let arr = FixedArray::make(2, r)
        arr[1] = tail_leaf
        (make_internal_node(arr, BITS), BITS)
      } else if can_push_in_node(r, shift) {
        (push_tail_into_node(r, shift, tail_leaf), shift)
      } else {
        let right_branch = new_path_with_tail(shift, tail_leaf)
        let arr = FixedArray::make(2, r)
        arr[1] = right_branch
        (make_internal_node(arr, shift + BITS), shift + BITS)
      }
  }
}

fn rrb_push_back(v : RrbVector, val : UInt64) -> RrbVector {
  let tlen = v.tail.length()
  if tlen < BRANCH {
    let next_tail = FixedArray::make(tlen + 1, val)
    for i = 0; i < tlen; i = i + 1 {
      next_tail[i] = v.tail[i]
    }
    return RrbVector::{ len: v.len + 1, shift: v.shift, root: v.root, tail: next_tail }
  }

  let (new_root, new_shift) = push_tail_to_root(v.root, v.shift, Leaf(v.tail))
  let next_tail = FixedArray::make(1, val)
  RrbVector::{
    len: v.len + 1,
    shift: new_shift,
    root: Some(new_root),
    tail: next_tail,
  }
}

fn node_fold_hash(node : RrbNode, acc_in : UInt64) -> UInt64 {
  let mut h = acc_in
  match node {
    Leaf(elems) => {
      for i = 0; i < elems.length(); i = i + 1 {
        h = fnv_mix(h, elems[i])
      }
      h
    }
    Balanced(children) => {
      for i = 0; i < children.length(); i = i + 1 {
        h = node_fold_hash(children[i], h)
      }
      h
    }
    Relaxed(children, _) => {
      for i = 0; i < children.length(); i = i + 1 {
        h = node_fold_hash(children[i], h)
      }
      h
    }
  }
}

fn rrb_fold_hash(v : RrbVector) -> UInt64 {
  let mut h = fnv_mix(14695981039346656037UL, v.len.to_uint64())
  h = fnv_mix(h, v.shift.to_uint64())
  match v.root {
    Some(r) => h = node_fold_hash(r, h)
    None => ()
  }
  for i = 0; i < v.tail.length(); i = i + 1 {
    h = fnv_mix(h, v.tail[i])
  }
  h
}
