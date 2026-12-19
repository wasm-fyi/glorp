// Purely functional 32-way persistent Hash Array Mapped Trie (HAMT) in WasmGC

pub enum Hamt[V] {
  Empty
  Leaf(UInt, String, V)
  Collision(UInt, Array[(String, V)])
  BitmapNode(UInt, FixedArray[Hamt[V]])
}

pub fn popcnt32(x : UInt) -> Int {
  let mut v = x
  v = v - ((v >> 1) & 0x55555555U)
  v = (v & 0x33333333U) + ((v >> 2) & 0x33333333U)
  v = (v + (v >> 4)) & 0x0f0f0f0fU
  ((v * 0x01010101U) >> 24).reinterpret_as_int()
}

pub fn fnv1a_32(s : String) -> UInt {
  // Force deliberate collisions on keys starting with "col_" to stress Collision buckets
  if s.length() >= 4 && s[0] == 'c' && s[1] == 'o' && s[2] == 'l' && s[3] == '_' {
    return 0xCAFEBABEU
  }
  let mut h = 0x811c9dc5U
  for i = 0; i < s.length(); i = i + 1 {
    h = (h ^ s[i].to_int().reinterpret_as_uint()) * 0x01000193U
  }
  h
}

fn bit_pos(hash : UInt, shift : Int) -> UInt {
  1U << ((hash >> shift) & 31U).reinterpret_as_int()
}

fn sparse_index(bitmap : UInt, bit : UInt) -> Int {
  popcnt32(bitmap & (bit - 1U))
}

pub fn[V] Hamt::empty() -> Hamt[V] {
  Empty
}

pub fn[V] Hamt::get(self : Hamt[V], key : String) -> V? {
  let h = fnv1a_32(key)
  let mut cur = self
  let mut shift = 0
  while true {
    match cur {
      Empty => return None
      Leaf(lh, lk, lv) => return if lh == h && lk == key { Some(lv) } else { None }
      Collision(ch, bucket) => {
        if ch != h {
          return None
        }
        for i = 0; i < bucket.length(); i = i + 1 {
          let (bk, bv) = bucket[i]
          if bk == key {
            return Some(bv)
          }
        }
        return None
      }
      BitmapNode(bitmap, children) => {
        let bit = bit_pos(h, shift)
        if (bitmap & bit) == 0U {
          return None
        }
        cur = children[sparse_index(bitmap, bit)]
        shift = shift + 5
      }
    }
  }
  None
}

fn[V] make_two_leaves(
  shift : Int,
  h1 : UInt,
  k1 : String,
  v1 : V,
  h2 : UInt,
  k2 : String,
  v2 : V,
) -> Hamt[V] {
  if h1 == h2 {
    return Collision(h1, [(k1, v1), (k2, v2)])
  }
  let b1 = bit_pos(h1, shift)
  let b2 = bit_pos(h2, shift)
  if b1 == b2 {
    let sub = make_two_leaves(shift + 5, h1, k1, v1, h2, k2, v2)
    return BitmapNode(b1, [sub])
  }
  let n1 = Leaf(h1, k1, v1)
  let n2 = Leaf(h2, k2, v2)
  let arr : FixedArray[Hamt[V]] = if b1 < b2 { [n1, n2] } else { [n2, n1] }
  BitmapNode(b1 | b2, arr)
}

fn[V] clone_set(
  src : FixedArray[Hamt[V]],
  idx : Int,
  val : Hamt[V],
) -> FixedArray[Hamt[V]] {
  let n = src.length()
  let dst = FixedArray::make(n, Empty)
  for i = 0; i < n; i = i + 1 {
    dst[i] = if i == idx { val } else { src[i] }
  }
  dst
}

fn[V] clone_insert(
  src : FixedArray[Hamt[V]],
  idx : Int,
  val : Hamt[V],
) -> FixedArray[Hamt[V]] {
  let n = src.length()
  let dst = FixedArray::make(n + 1, Empty)
  for i = 0; i < idx; i = i + 1 {
    dst[i] = src[i]
  }
  dst[idx] = val
  for i = idx; i < n; i = i + 1 {
    dst[i + 1] = src[i]
  }
  dst
}

fn[V] clone_remove(src : FixedArray[Hamt[V]], idx : Int) -> FixedArray[Hamt[V]] {
  let n = src.length()
  let dst = FixedArray::make(n - 1, Empty)
  for i = 0; i < idx; i = i + 1 {
    dst[i] = src[i]
  }
  for i = idx + 1; i < n; i = i + 1 {
    dst[i - 1] = src[i]
  }
  dst
}

fn[V] insert_at(
  node : Hamt[V],
  shift : Int,
  hash : UInt,
  key : String,
  val : V,
) -> (Hamt[V], Bool) {
  match node {
    Empty => (Leaf(hash, key, val), true)
    Leaf(lh, lk, lv) =>
      if lh == hash && lk == key {
        (Leaf(hash, key, val), false)
      } else {
        (make_two_leaves(shift, lh, lk, lv, hash, key, val), true)
      }
    Collision(ch, bucket) =>
      if ch == hash {
        let len = bucket.length()
        let next_bucket = Array::new(capacity=len + 1)
        let mut replaced = false
        for i = 0; i < len; i = i + 1 {
          let (bk, bv) = bucket[i]
          if bk == key {
            next_bucket.push((key, val))
            replaced = true
          } else {
            next_bucket.push((bk, bv))
          }
        }
        if not(replaced) {
          next_bucket.push((key, val))
        }
        (Collision(ch, next_bucket), not(replaced))
      } else {
        let bit_c = bit_pos(ch, shift)
        let bit_n = bit_pos(hash, shift)
        let cur_node = BitmapNode(bit_c, [node])
        if bit_c == bit_n {
          let (sub, added) = insert_at(node, shift + 5, hash, key, val)
          (BitmapNode(bit_c, [sub]), added)
        } else {
          insert_at(cur_node, shift, hash, key, val)
        }
      }
    BitmapNode(bitmap, children) => {
      let bit = bit_pos(hash, shift)
      let idx = sparse_index(bitmap, bit)
      if (bitmap & bit) == 0U {
        let next_children = clone_insert(children, idx, Leaf(hash, key, val))
        (BitmapNode(bitmap | bit, next_children), true)
      } else {
        let (next_child, added) = insert_at(
          children[idx],
          shift + 5,
          hash,
          key,
          val,
        )
        let next_children = clone_set(children, idx, next_child)
        (BitmapNode(bitmap, next_children), added)
      }
    }
  }
}

pub fn[V] Hamt::set(self : Hamt[V], key : String, val : V) -> (Hamt[V], Bool) {
  insert_at(self, 0, fnv1a_32(key), key, val)
}

fn[V] remove_at(
  node : Hamt[V],
  shift : Int,
  hash : UInt,
  key : String,
) -> (Hamt[V], Bool) {
  match node {
    Empty => (Empty, false)
    Leaf(lh, lk, _) =>
      if lh == hash && lk == key {
        (Empty, true)
      } else {
        (node, false)
      }
    Collision(ch, bucket) => {
      if ch != hash {
        return (node, false)
      }
      let len = bucket.length()
      let mut found = false
      let next_bucket = Array::new(capacity=len)
      for i = 0; i < len; i = i + 1 {
        let (bk, bv) = bucket[i]
        if bk == key {
          found = true
        } else {
          next_bucket.push((bk, bv))
        }
      }
      if not(found) {
        return (node, false)
      }
      if next_bucket.length() == 1 {
        let (k0, v0) = next_bucket[0]
        return (Leaf(ch, k0, v0), true)
      }
      (Collision(ch, next_bucket), true)
    }
    BitmapNode(bitmap, children) => {
      let bit = bit_pos(hash, shift)
      if (bitmap & bit) == 0U {
        return (node, false)
      }
      let idx = sparse_index(bitmap, bit)
      let (next_child, removed) = remove_at(children[idx], shift + 5, hash, key)
      if not(removed) {
        return (node, false)
      }
      match next_child {
        Empty => {
          let new_bitmap = bitmap ^ bit
          if new_bitmap == 0U {
            return (Empty, true)
          }
          let next_children = clone_remove(children, idx)
          if next_children.length() == 1 {
            match next_children[0] {
              Leaf(_, _, _) | Collision(_, _) => return (next_children[0], true)
              _ => ()
            }
          }
          (BitmapNode(new_bitmap, next_children), true)
        }
        _ => {
          let next_children = clone_set(children, idx, next_child)
          if next_children.length() == 1 {
            match next_child {
              Leaf(_, _, _) | Collision(_, _) => return (next_child, true)
              _ => ()
            }
          }
          (BitmapNode(bitmap, next_children), true)
        }
      }
    }
  }
}

pub fn[V] Hamt::remove(self : Hamt[V], key : String) -> (Hamt[V], Bool) {
  remove_at(self, 0, fnv1a_32(key), key)
}

pub fn[V, A] Hamt::fold(self : Hamt[V], init : A, f : (A, String, V) -> A) -> A {
  match self {
    Empty => init
    Leaf(_, k, v) => f(init, k, v)
    Collision(_, bucket) => {
      let mut acc = init
      for i = 0; i < bucket.length(); i = i + 1 {
        let (k, v) = bucket[i]
        acc = f(acc, k, v)
      }
      acc
    }
    BitmapNode(_, children) => {
      let mut acc = init
      for i = 0; i < children.length(); i = i + 1 {
        acc = children[i].fold(acc, f)
      }
      acc
    }
  }
}

pub fn[V] Hamt::stats(self : Hamt[V], depth : Int) -> (Int, Int) {
  match self {
    Empty => (0, depth)
    Leaf(_, _, _) => (1, depth)
    Collision(_, bucket) => (bucket.length(), depth)
    BitmapNode(_, children) => {
      let mut count = 0
      let mut max_d = depth
      for i = 0; i < children.length(); i = i + 1 {
        let (c, d) = children[i].stats(depth + 1)
        count = count + c
        if d > max_d {
          max_d = d
        }
      }
      (count, max_d)
    }
  }
}

pub fn[V] Hamt::union_with(
  self : Hamt[V],
  other : Hamt[V],
  combine : (V, V) -> V,
) -> Hamt[V] {
  match (self, other) {
    (Empty, r) => r
    (l, Empty) => l
    (Leaf(_, k, lv), r) =>
      match r.get(k) {
        Some(rv) => {
          let (res, _) = r.set(k, combine(lv, rv))
          res
        }
        None => {
          let (res, _) = r.set(k, lv)
          res
        }
      }
    (l, Leaf(_, k, rv)) =>
      match l.get(k) {
        Some(lv) => {
          let (res, _) = l.set(k, combine(lv, rv))
          res
        }
        None => {
          let (res, _) = l.set(k, rv)
          res
        }
      }
    (l, r) =>
      r.fold(l, fn(acc, k, rv) {
        match acc.get(k) {
          Some(lv) => {
            let (res, _) = acc.set(k, combine(lv, rv))
            res
          }
          None => {
            let (res, _) = acc.set(k, rv)
            res
          }
        }
      })
  }
}

pub fn[V] Hamt::intersect_with(
  self : Hamt[V],
  other : Hamt[V],
  combine : (V, V) -> V,
) -> Hamt[V] {
  self.fold(Empty, fn(acc, k, lv) {
    match other.get(k) {
      Some(rv) => {
        let (res, _) = acc.set(k, combine(lv, rv))
        res
      }
      None => acc
    }
  })
}

pub fn[V] Hamt::diff(self : Hamt[V], other : Hamt[V]) -> Hamt[V] {
  other.fold(self, fn(acc, k, _) {
    let (res, _) = acc.remove(k)
    res
  })
}
