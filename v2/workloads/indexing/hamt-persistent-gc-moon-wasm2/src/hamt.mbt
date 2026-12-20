pub suberror HamtError {
  KeyMissing(Int)
}

pub enum HamtNode {
  Empty
  Leaf(UInt, Int, Int64)
  Collision(UInt, Array[(Int, Int64)])
  Bitmap(UInt, FixedArray[HamtNode])
}

pub struct Hamt {
  root : HamtNode
  size : Int
}

pub fn Hamt::empty() -> Hamt {
  { root: Empty, size: 0 }
}

/// Deterministic 32-bit hash with deliberate collision bucket for keys >= 1_000_000
fn key_hash(k : Int) -> UInt {
  if k >= 1000000 && k < 1000064 {
    0xDEAD_BEEFU
  } else {
    let mut x = k.reinterpret_as_uint()
    x = (x ^ (x >> 16)) * 0x85EBCA6BU
    x = (x ^ (x >> 13)) * 0xC2B2AE35U
    x ^ (x >> 16)
  }
}

fn bitpos(hash : UInt, shift : Int) -> UInt {
  let frag = ((hash >> shift) & 31U).reinterpret_as_int()
  1U << frag
}

fn sparse_index(bitmap : UInt, bit : UInt) -> Int {
  (bitmap & (bit - 1U)).popcnt()
}

fn array_replace(arr : FixedArray[HamtNode], idx : Int, val : HamtNode) -> FixedArray[HamtNode] {
  let n = arr.length()
  let out = FixedArray::make(n, Empty)
  for i = 0; i < n; i = i + 1 {
    out[i] = if i == idx { val } else { arr[i] }
  }
  out
}

fn array_insert(arr : FixedArray[HamtNode], idx : Int, val : HamtNode) -> FixedArray[HamtNode] {
  let n = arr.length()
  let out = FixedArray::make(n + 1, Empty)
  for i = 0; i < idx; i = i + 1 {
    out[i] = arr[i]
  }
  out[idx] = val
  for i = idx; i < n; i = i + 1 {
    out[i + 1] = arr[i]
  }
  out
}

fn array_remove(arr : FixedArray[HamtNode], idx : Int) -> FixedArray[HamtNode] {
  let n = arr.length()
  let out = FixedArray::make(n - 1, Empty)
  for i = 0; i < idx; i = i + 1 {
    out[i] = arr[i]
  }
  for i = idx + 1; i < n; i = i + 1 {
    out[i - 1] = arr[i]
  }
  out
}

fn make_two(
  shift : Int,
  h1 : UInt,
  n1 : HamtNode,
  h2 : UInt,
  k2 : Int,
  v2 : Int64,
) -> HamtNode {
  if shift >= 32 {
    let entries : Array[(Int, Int64)] = []
    match n1 {
      Leaf(_, k1, v1) => {
        entries.push((k1, v1))
        entries.push((k2, v2))
        Collision(h1, entries)
      }
      Collision(_, prev) => {
        for pair in prev {
          entries.push(pair)
        }
        entries.push((k2, v2))
        Collision(h1, entries)
      }
      _ => n1
    }
  } else {
    let b1 = bitpos(h1, shift)
    let b2 = bitpos(h2, shift)
    if b1 == b2 {
      let child = make_two(shift + 5, h1, n1, h2, k2, v2)
      let arr = FixedArray::make(1, child)
      Bitmap(b1, arr)
    } else {
      let arr = FixedArray::make(2, Empty)
      if b1 < b2 {
        arr[0] = n1
        arr[1] = Leaf(h2, k2, v2)
      } else {
        arr[0] = Leaf(h2, k2, v2)
        arr[1] = n1
      }
      Bitmap(b1 | b2, arr)
    }
  }
}

fn node_assoc(
  node : HamtNode,
  shift : Int,
  hash : UInt,
  key : Int,
  val : Int64,
) -> (HamtNode, Bool) {
  match node {
    Empty => (Leaf(hash, key, val), true)
    Leaf(lh, lk, lv) => {
      if lk == key {
        if lv == val {
          (node, false)
        } else {
          (Leaf(hash, key, val), false)
        }
      } else if lh == hash {
        let entries : Array[(Int, Int64)] = [(lk, lv), (key, val)]
        (Collision(hash, entries), true)
      } else {
        (make_two(shift, lh, node, hash, key, val), true)
      }
    }
    Collision(ch, entries) => {
      if ch != hash {
        (make_two(shift, ch, node, hash, key, val), true)
      } else {
        let next_entries : Array[(Int, Int64)] = []
        let mut found = false
        for pair in entries {
          if pair.0 == key {
            next_entries.push((key, val))
            found = true
          } else {
            next_entries.push(pair)
          }
        }
        if !found {
          next_entries.push((key, val))
        }
        (Collision(ch, next_entries), !found)
      }
    }
    Bitmap(bm, children) => {
      let bit = bitpos(hash, shift)
      let idx = sparse_index(bm, bit)
      if (bm & bit) != 0U {
        let (new_child, added) = node_assoc(children[idx], shift + 5, hash, key, val)
        (Bitmap(bm, array_replace(children, idx, new_child)), added)
      } else {
        let new_leaf = Leaf(hash, key, val)
        (Bitmap(bm | bit, array_insert(children, idx, new_leaf)), true)
      }
    }
  }
}

fn node_dissoc(
  node : HamtNode,
  shift : Int,
  hash : UInt,
  key : Int,
) -> (HamtNode, Bool) {
  match node {
    Empty => (Empty, false)
    Leaf(_, lk, _) => {
      if lk == key {
        (Empty, true)
      } else {
        (node, false)
      }
    }
    Collision(ch, entries) => {
      if ch != hash {
        (node, false)
      } else {
        let next_entries : Array[(Int, Int64)] = []
        let mut removed = false
        for pair in entries {
          if pair.0 == key {
            removed = true
          } else {
            next_entries.push(pair)
          }
        }
        if !removed {
          (node, false)
        } else if next_entries.length() == 1 {
          let p = next_entries[0]
          (Leaf(ch, p.0, p.1), true)
        } else {
          (Collision(ch, next_entries), true)
        }
      }
    }
    Bitmap(bm, children) => {
      let bit = bitpos(hash, shift)
      if (bm & bit) == 0U {
        (node, false)
      } else {
        let idx = sparse_index(bm, bit)
        let (new_child, removed) = node_dissoc(children[idx], shift + 5, hash, key)
        if !removed {
          (node, false)
        } else {
          match new_child {
            Empty => {
              let nbm = bm & bit.lnot()
              if nbm == 0U {
                (Empty, true)
              } else {
                let shrunk = array_remove(children, idx)
                if shrunk.length() == 1 {
                  match shrunk[0] {
                    Leaf(_, _, _) | Collision(_, _) => (shrunk[0], true)
                    _ => (Bitmap(nbm, shrunk), true)
                  }
                } else {
                  (Bitmap(nbm, shrunk), true)
                }
              }
            }
            _ => (Bitmap(bm, array_replace(children, idx, new_child)), true)
          }
        }
      }
    }
  }
}

fn node_get(node : HamtNode, shift : Int, hash : UInt, key : Int) -> Int64? {
  match node {
    Empty => None
    Leaf(_, lk, lv) => if lk == key { Some(lv) } else { None }
    Collision(ch, entries) => {
      if ch != hash {
        None
      } else {
        let mut res : Int64? = None
        for pair in entries {
          if pair.0 == key {
            res = Some(pair.1)
            break
          }
        }
        res
      }
    }
    Bitmap(bm, children) => {
      let bit = bitpos(hash, shift)
      if (bm & bit) == 0U {
        None
      } else {
        let idx = sparse_index(bm, bit)
        node_get(children[idx], shift + 5, hash, key)
      }
    }
  }
}

fn node_fold(node : HamtNode, acc : UInt64) -> UInt64 {
  match node {
    Empty => acc
    Leaf(lh, lk, lv) => {
      let mut h = acc ^ lh.to_uint64()
      h = (h ^ lk.to_int64().reinterpret_as_uint64()) * 1099511628211UL
      (h ^ lv.reinterpret_as_uint64()) * 1099511628211UL
    }
    Collision(ch, entries) => {
      let mut h = acc ^ ch.to_uint64()
      for pair in entries {
        h = (h ^ pair.0.to_int64().reinterpret_as_uint64()) * 1099511628211UL
        h = (h ^ pair.1.reinterpret_as_uint64()) * 1099511628211UL
      }
      h
    }
    Bitmap(bm, children) => {
      let mut h = (acc ^ bm.to_uint64()) * 1099511628211UL
      for i = 0; i < children.length(); i = i + 1 {
        h = node_fold(children[i], h)
      }
      h
    }
  }
}

pub fn Hamt::assoc(self : Hamt, key : Int, val : Int64) -> Hamt {
  let h = key_hash(key)
  let (nr, added) = node_assoc(self.root, 0, h, key, val)
  { root: nr, size: if added { self.size + 1 } else { self.size } }
}

pub fn Hamt::dissoc(self : Hamt, key : Int) -> Hamt {
  let h = key_hash(key)
  let (nr, removed) = node_dissoc(self.root, 0, h, key)
  { root: nr, size: if removed { self.size - 1 } else { self.size } }
}

pub fn Hamt::get(self : Hamt, key : Int) -> Int64? {
  let h = key_hash(key)
  node_get(self.root, 0, h, key)
}

pub fn Hamt::get_or_raise(self : Hamt, key : Int) -> Int64 raise HamtError {
  match self.get(key) {
    Some(v) => v
    None => raise KeyMissing(key)
  }
}

pub fn Hamt::digest(self : Hamt) -> UInt64 {
  let h = node_fold(self.root, 14695981039346656037UL)
  (h ^ self.size.to_int64().reinterpret_as_uint64()) * 1099511628211UL
}
