// ============================================================================
// Copy-on-Write Persistent ART Lookup, Insert, Delete, Grow & Shrink
// ============================================================================

fn node_header(node : ArtNode) -> InnerHeader {
  match node {
    N4(h, _, _, _) | N16(h, _, _, _) | N48(h, _, _, _) | N256(h, _, _) => h
    _ => { prefix: FixedArray::make(0, b'\x00'), exact: None }
  }
}

fn with_header(node : ArtNode, h : InnerHeader) -> ArtNode {
  match node {
    N4(_, ks, cs, len) => N4(h, ks, cs, len)
    N16(_, ks, cs, len) => N16(h, ks, cs, len)
    N48(_, idx, cs, len) => N48(h, idx, cs, len)
    N256(_, cs, len) => N256(h, cs, len)
    _ => node
  }
}

fn find_child(node : ArtNode, b : Byte) -> (Int, ArtNode) {
  let bi = b.to_int()
  match node {
    N4(_, ks, cs, len) => {
      for i = 0; i < len; i = i + 1 {
        if ks[i] == b {
          return (i, cs[i])
        }
      }
      (-1, Empty)
    }
    N16(_, ks, cs, len) => {
      let mut lo = 0
      let mut hi = len - 1
      while lo <= hi {
        let mid = (lo + hi) >> 1
        let km = ks[mid].to_int()
        if km == bi {
          return (mid, cs[mid])
        } else if km < bi {
          lo = mid + 1
        } else {
          hi = mid - 1
        }
      }
      (-1, Empty)
    }
    N48(_, idx, cs, _) => {
      let slot = idx[bi]
      if slot >= 0 {
        (slot, cs[slot])
      } else {
        (-1, Empty)
      }
    }
    N256(_, cs, _) => {
      match cs[bi] {
        Empty => (-1, Empty)
        c => (bi, c)
      }
    }
    _ => (-1, Empty)
  }
}

fn art_get(node : ArtNode, key : FixedArray[Byte], depth : Int) -> ArtLeaf? {
  let mut cur = node
  let mut d = depth
  while true {
    match cur {
      Empty => return None
      Leaf(lf) => return if bytes_eq(lf.key, key) { Some(lf) } else { None }
      N4(h, _, _, _) | N16(h, _, _, _) | N48(h, _, _, _) | N256(h, _, _) => {
        let pm = prefix_match_len(h.prefix, key, d)
        if pm < h.prefix.length() {
          return None
        }
        d = d + pm
        if d == key.length() {
          return h.exact
        }
        let (slot, child) = find_child(cur, key[d])
        if slot < 0 {
          return None
        }
        cur = child
        d = d + 1
      }
    }
  }
  None
}

fn cow_replace_child(node : ArtNode, slot : Int, new_child : ArtNode) -> ArtNode {
  match node {
    N4(h, ks, cs, len) => {
      let cs2 = copy_node_arr(cs, 4)
      cs2[slot] = new_child
      N4(h, ks, cs2, len)
    }
    N16(h, ks, cs, len) => {
      let cs2 = copy_node_arr(cs, 16)
      cs2[slot] = new_child
      N16(h, ks, cs2, len)
    }
    N48(h, idx, cs, len) => {
      let cs2 = copy_node_arr(cs, 48)
      cs2[slot] = new_child
      N48(h, idx, cs2, len)
    }
    N256(h, cs, len) => {
      let cs2 = copy_node_arr(cs, 256)
      cs2[slot] = new_child
      N256(h, cs2, len)
    }
    _ => node
  }
}

fn insert_sorted_kv(
  ks_src : FixedArray[Byte],
  cs_src : FixedArray[ArtNode],
  len : Int,
  cap : Int,
  b : Byte,
  child : ArtNode,
) -> (FixedArray[Byte], FixedArray[ArtNode]) {
  let ks = FixedArray::make(cap, b'\x00')
  let cs = FixedArray::make(cap, Empty)
  let bi = b.to_int()
  let mut pos = 0
  while pos < len && ks_src[pos].to_int() < bi {
    ks[pos] = ks_src[pos]
    cs[pos] = cs_src[pos]
    pos = pos + 1
  }
  ks[pos] = b
  cs[pos] = child
  for i = pos; i < len; i = i + 1 {
    ks[i + 1] = ks_src[i]
    cs[i + 1] = cs_src[i]
  }
  (ks, cs)
}

fn cow_add_child(node : ArtNode, b : Byte, child : ArtNode) -> ArtNode {
  let bi = b.to_int()
  match node {
    N4(h, ks, cs, len) => {
      if len < 4 {
        let (ks2, cs2) = insert_sorted_kv(ks, cs, len, 4, b, child)
        N4(h, ks2, cs2, len + 1)
      } else {
        // Grow N4 -> N16
        let (ks2, cs2) = insert_sorted_kv(ks, cs, 4, 16, b, child)
        N16(h, ks2, cs2, 5)
      }
    }
    N16(h, ks, cs, len) => {
      if len < 16 {
        let (ks2, cs2) = insert_sorted_kv(ks, cs, len, 16, b, child)
        N16(h, ks2, cs2, len + 1)
      } else {
        // Grow N16 -> N48
        let idx = FixedArray::make(256, -1)
        let cs2 = FixedArray::make(48, Empty)
        for i = 0; i < 16; i = i + 1 {
          idx[ks[i].to_int()] = i
          cs2[i] = cs[i]
        }
        idx[bi] = 16
        cs2[16] = child
        N48(h, idx, cs2, 17)
      }
    }
    N48(h, idx, cs, len) => {
      if len < 48 {
        let idx2 = copy_int_arr(idx, 256, -1)
        let cs2 = copy_node_arr(cs, 48)
        // Find first free slot
        let mut free_slot = 0
        while free_slot < 48 {
          match cs2[free_slot] {
            Empty => break
            _ => free_slot = free_slot + 1
          }
        }
        idx2[bi] = free_slot
        cs2[free_slot] = child
        N48(h, idx2, cs2, len + 1)
      } else {
        // Grow N48 -> N256
        let cs2 = FixedArray::make(256, Empty)
        for i = 0; i < 256; i = i + 1 {
          let s = idx[i]
          if s >= 0 {
            cs2[i] = cs[s]
          }
        }
        cs2[bi] = child
        N256(h, cs2, 49)
      }
    }
    N256(h, cs, len) => {
      let cs2 = copy_node_arr(cs, 256)
      cs2[bi] = child
      N256(h, cs2, len + 1)
    }
    _ => node
  }
}

fn make_n4_pair(
  h : InnerHeader,
  b1 : Byte,
  c1 : ArtNode,
  b2 : Byte,
  c2 : ArtNode,
) -> ArtNode {
  let ks = FixedArray::make(4, b'\x00')
  let cs = FixedArray::make(4, Empty)
  if b1.to_int() < b2.to_int() {
    ks[0] = b1
    cs[0] = c1
    ks[1] = b2
    cs[1] = c2
  } else {
    ks[0] = b2
    cs[0] = c2
    ks[1] = b1
    cs[1] = c1
  }
  N4(h, ks, cs, 2)
}

fn make_n4_single(h : InnerHeader, b : Byte, c : ArtNode) -> ArtNode {
  let ks = FixedArray::make(4, b'\x00')
  let cs = FixedArray::make(4, Empty)
  ks[0] = b
  cs[0] = c
  N4(h, ks, cs, 1)
}

fn art_insert(
  node : ArtNode,
  key : FixedArray[Byte],
  val : UInt64,
  epoch : Int,
  depth : Int,
) -> (ArtNode, Bool) {
  let new_leaf : ArtLeaf = { key, val, epoch }
  match node {
    Empty => (Leaf(new_leaf), true)
    Leaf(lf) => {
      if bytes_eq(lf.key, key) {
        return (Leaf(new_leaf), false)
      }
      let lcp = lcp_from(lf.key, key, depth)
      let pfx = slice_bytes(key, depth, depth + lcp)
      let d2 = depth + lcp
      if d2 == lf.key.length() {
        let h : InnerHeader = { prefix: pfx, exact: Some(lf) }
        (make_n4_single(h, key[d2], Leaf(new_leaf)), true)
      } else if d2 == key.length() {
        let h : InnerHeader = { prefix: pfx, exact: Some(new_leaf) }
        (make_n4_single(h, lf.key[d2], Leaf(lf)), true)
      } else {
        let h : InnerHeader = { prefix: pfx, exact: None }
        (make_n4_pair(h, lf.key[d2], Leaf(lf), key[d2], Leaf(new_leaf)), true)
      }
    }
    _ => {
      let hdr = node_header(node)
      let pm = prefix_match_len(hdr.prefix, key, depth)
      if pm < hdr.prefix.length() {
        // Split compressed prefix at pm
        let common = slice_bytes(hdr.prefix, 0, pm)
        let old_b = hdr.prefix[pm]
        let rem_pfx = slice_bytes(hdr.prefix, pm + 1, hdr.prefix.length())
        let old_trimmed = with_header(node, { prefix: rem_pfx, exact: hdr.exact })
        let d2 = depth + pm
        if d2 == key.length() {
          let nh : InnerHeader = { prefix: common, exact: Some(new_leaf) }
          return (make_n4_single(nh, old_b, old_trimmed), true)
        } else {
          let nh : InnerHeader = { prefix: common, exact: None }
          return (make_n4_pair(nh, old_b, old_trimmed, key[d2], Leaf(new_leaf)), true)
        }
      }
      let d2 = depth + pm
      if d2 == key.length() {
        let inserted = match hdr.exact {
          None => true
          Some(_) => false
        }
        let nh : InnerHeader = { prefix: hdr.prefix, exact: Some(new_leaf) }
        return (with_header(node, nh), inserted)
      }
      let kb = key[d2]
      let (slot, child) = find_child(node, kb)
      if slot >= 0 {
        let (child2, ins) = art_insert(child, key, val, epoch, d2 + 1)
        (cow_replace_child(node, slot, child2), ins)
      } else {
        (cow_add_child(node, kb, Leaf(new_leaf)), true)
      }
    }
  }
}

fn prepend_prefix(node : ArtNode, pfx : FixedArray[Byte], mid : Byte) -> ArtNode {
  match node {
    Empty | Leaf(_) => node
    _ => {
      let h = node_header(node)
      let np = concat_prefix_byte(pfx, mid, h.prefix)
      with_header(node, { prefix: np, exact: h.exact })
    }
  }
}

fn maybe_collapse(node : ArtNode) -> ArtNode {
  match node {
    N4(h, ks, cs, len) => {
      if len == 0 {
        match h.exact {
          Some(lf) => Leaf(lf)
          None => Empty
        }
      } else if len == 1 {
        match h.exact {
          Some(_) => node
          None => prepend_prefix(cs[0], h.prefix, ks[0])
        }
      } else {
        node
      }
    }
    _ => node
  }
}

fn cow_remove_child(node : ArtNode, b : Byte, slot : Int) -> ArtNode {
  let bi = b.to_int()
  match node {
    N4(h, ks, cs, len) => {
      let ks2 = FixedArray::make(4, b'\x00')
      let cs2 = FixedArray::make(4, Empty)
      let mut j = 0
      for i = 0; i < len; i = i + 1 {
        if i != slot {
          ks2[j] = ks[i]
          cs2[j] = cs[i]
          j = j + 1
        }
      }
      maybe_collapse(N4(h, ks2, cs2, len - 1))
    }
    N16(h, ks, cs, len) => {
      let new_len = len - 1
      if new_len <= 3 {
        // Shrink N16 -> N4
        let ks2 = FixedArray::make(4, b'\x00')
        let cs2 = FixedArray::make(4, Empty)
        let mut j = 0
        for i = 0; i < len; i = i + 1 {
          if i != slot {
            ks2[j] = ks[i]
            cs2[j] = cs[i]
            j = j + 1
          }
        }
        N4(h, ks2, cs2, new_len)
      } else {
        let ks2 = FixedArray::make(16, b'\x00')
        let cs2 = FixedArray::make(16, Empty)
        let mut j = 0
        for i = 0; i < len; i = i + 1 {
          if i != slot {
            ks2[j] = ks[i]
            cs2[j] = cs[i]
            j = j + 1
          }
        }
        N16(h, ks2, cs2, new_len)
      }
    }
    N48(h, idx, cs, len) => {
      let new_len = len - 1
      if new_len <= 12 {
        // Shrink N48 -> N16 (collecting sorted keys)
        let ks2 = FixedArray::make(16, b'\x00')
        let cs2 = FixedArray::make(16, Empty)
        let mut j = 0
        for k = 0; k < 256; k = k + 1 {
          let s = idx[k]
          if s >= 0 && k != bi {
            ks2[j] = k.to_byte()
            cs2[j] = cs[s]
            j = j + 1
          }
        }
        N16(h, ks2, cs2, j)
      } else {
        let idx2 = copy_int_arr(idx, 256, -1)
        let cs2 = copy_node_arr(cs, 48)
        idx2[bi] = -1
        cs2[slot] = Empty
        N48(h, idx2, cs2, new_len)
      }
    }
    N256(h, cs, len) => {
      let new_len = len - 1
      if new_len <= 37 {
        // Shrink N256 -> N48
        let idx2 = FixedArray::make(256, -1)
        let cs2 = FixedArray::make(48, Empty)
        let mut j = 0
        for k = 0; k < 256; k = k + 1 {
          if k != bi {
            match cs[k] {
              Empty => ()
              c => {
                idx2[k] = j
                cs2[j] = c
                j = j + 1
              }
            }
          }
        }
        N48(h, idx2, cs2, j)
      } else {
        let cs2 = copy_node_arr(cs, 256)
        cs2[bi] = Empty
        N256(h, cs2, new_len)
      }
    }
    _ => node
  }
}

fn art_delete(node : ArtNode, key : FixedArray[Byte], depth : Int) -> (ArtNode, Bool) {
  match node {
    Empty => (Empty, false)
    Leaf(lf) => {
      if bytes_eq(lf.key, key) {
        (Empty, true)
      } else {
        (node, false)
      }
    }
    _ => {
      let hdr = node_header(node)
      let pm = prefix_match_len(hdr.prefix, key, depth)
      if pm < hdr.prefix.length() {
        return (node, false)
      }
      let d2 = depth + pm
      if d2 == key.length() {
        match hdr.exact {
          None => (node, false)
          Some(_) => {
            let n2 = with_header(node, { prefix: hdr.prefix, exact: None })
            (maybe_collapse(n2), true)
          }
        }
      } else {
        let kb = key[d2]
        let (slot, child) = find_child(node, kb)
        if slot < 0 {
          return (node, false)
        }
        let (child2, deleted) = art_delete(child, key, d2 + 1)
        if !deleted {
          return (node, false)
        }
        match child2 {
          Empty => (cow_remove_child(node, kb, slot), true)
          _ => (cow_replace_child(node, slot, child2), true)
        }
      }
    }
  }
}
