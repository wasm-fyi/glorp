// Functional Okasaki / Kahrs Red-Black Tree via WasmGC discriminated ADTs

pub enum RbTree[K, V] {
  Empty
  Red(RbTree[K, V], K, V, RbTree[K, V])
  Black(RbTree[K, V], K, V, RbTree[K, V])
}

pub fn[K, V] RbTree::empty() -> RbTree[K, V] {
  Empty
}

fn[K, V] make_black(t : RbTree[K, V]) -> RbTree[K, V] {
  match t {
    Empty => Empty
    Red(l, k, v, r) | Black(l, k, v, r) => Black(l, k, v, r)
  }
}

fn[K, V] make_red(t : RbTree[K, V]) -> RbTree[K, V] {
  match t {
    Empty => Empty
    Red(l, k, v, r) | Black(l, k, v, r) => Red(l, k, v, r)
  }
}

// Okasaki's 4-case pattern-matching balance for Black(l, k, v, r)
fn[K, V] balance_black(
  l : RbTree[K, V],
  k : K,
  v : V,
  r : RbTree[K, V],
) -> RbTree[K, V] {
  match (l, r) {
    (Red(Red(a, kx, vx, b), ky, vy, c), d) =>
      Red(Black(a, kx, vx, b), ky, vy, Black(c, k, v, d))
    (Red(a, kx, vx, Red(b, ky, vy, c)), d) =>
      Red(Black(a, kx, vx, b), ky, vy, Black(c, k, v, d))
    (a, Red(Red(b, ky, vy, c), kz, vz, d)) =>
      Red(Black(a, k, v, b), ky, vy, Black(c, kz, vz, d))
    (a, Red(b, ky, vy, Red(c, kz, vz, d))) =>
      Red(Black(a, k, v, b), ky, vy, Black(c, kz, vz, d))
    _ => Black(l, k, v, r)
  }
}

pub fn[K : Compare, V] RbTree::lookup(self : RbTree[K, V], key : K) -> V? {
  match self {
    Empty => None
    Red(l, k, v, r) | Black(l, k, v, r) =>
      if key < k {
        l.lookup(key)
      } else if key > k {
        r.lookup(key)
      } else {
        Some(v)
      }
  }
}

fn[K : Compare, V] ins(t : RbTree[K, V], key : K, val : V) -> RbTree[K, V] {
  match t {
    Empty => Red(Empty, key, val, Empty)
    Red(l, k, v, r) =>
      if key < k {
        Red(ins(l, key, val), k, v, r)
      } else if key > k {
        Red(l, k, v, ins(r, key, val))
      } else {
        Red(l, key, val, r)
      }
    Black(l, k, v, r) =>
      if key < k {
        balance_black(ins(l, key, val), k, v, r)
      } else if key > k {
        balance_black(l, k, v, ins(r, key, val))
      } else {
        Black(l, key, val, r)
      }
  }
}

pub fn[K : Compare, V] RbTree::insert(
  self : RbTree[K, V],
  key : K,
  val : V,
) -> RbTree[K, V] {
  make_black(ins(self, key, val))
}

// Kahrs functional Red-Black deletion helpers
fn[K, V] bal_left(
  l : RbTree[K, V],
  k : K,
  v : V,
  r : RbTree[K, V],
) -> RbTree[K, V] {
  match (l, r) {
    (Red(a, kx, vx, b), c) => Red(Black(a, kx, vx, b), k, v, c)
    (a, Black(b, ky, vy, c)) => balance_black(a, k, v, Red(b, ky, vy, c))
    (a, Red(Black(b, ky, vy, c), kz, vz, d)) =>
      Red(Black(a, k, v, b), ky, vy, balance_black(c, kz, vz, make_red(d)))
    _ => Red(l, k, v, r)
  }
}

fn[K, V] bal_right(
  l : RbTree[K, V],
  k : K,
  v : V,
  r : RbTree[K, V],
) -> RbTree[K, V] {
  match (l, r) {
    (a, Red(b, ky, vy, c)) => Red(a, k, v, Black(b, ky, vy, c))
    (Black(a, kx, vx, b), c) => balance_black(Red(a, kx, vx, b), k, v, c)
    (Red(a, kx, vx, Black(b, ky, vy, c)), d) =>
      Red(balance_black(make_red(a), kx, vx, b), ky, vy, Black(c, k, v, d))
    _ => Red(l, k, v, r)
  }
}

fn[K, V] fuse(l : RbTree[K, V], r : RbTree[K, V]) -> RbTree[K, V] {
  match (l, r) {
    (Empty, x) => x
    (x, Empty) => x
    (Red(a, kx, vx, b), Red(c, ky, vy, d)) =>
      match fuse(b, c) {
        Red(b2, kz, vz, c2) => Red(Red(a, kx, vx, b2), kz, vz, Red(c2, ky, vy, d))
        bc => Red(a, kx, vx, Red(bc, ky, vy, d))
      }
    (Black(a, kx, vx, b), Black(c, ky, vy, d)) =>
      match fuse(b, c) {
        Red(b2, kz, vz, c2) =>
          Red(Black(a, kx, vx, b2), kz, vz, Black(c2, ky, vy, d))
        bc => bal_left(a, kx, vx, Black(bc, ky, vy, d))
      }
    (a, Red(b, ky, vy, c)) => Red(fuse(a, b), ky, vy, c)
    (Red(a, kx, vx, b), c) => Red(a, kx, vx, fuse(b, c))
  }
}

fn[K : Compare, V] del_node(t : RbTree[K, V], key : K) -> RbTree[K, V] {
  match t {
    Empty => Empty
    Red(l, k, v, r) | Black(l, k, v, r) =>
      if key < k {
        match l {
          Black(_, _, _, _) => bal_left(del_node(l, key), k, v, r)
          _ => Red(del_node(l, key), k, v, r)
        }
      } else if key > k {
        match r {
          Black(_, _, _, _) => bal_right(l, k, v, del_node(r, key))
          _ => Red(l, k, v, del_node(r, key))
        }
      } else {
        fuse(l, r)
      }
  }
}

pub fn[K : Compare, V] RbTree::remove(
  self : RbTree[K, V],
  key : K,
) -> RbTree[K, V] {
  make_black(del_node(self, key))
}

pub fn[K : Compare, V, A] RbTree::range_fold(
  self : RbTree[K, V],
  lo : K,
  hi : K,
  init : A,
  f : (A, K, V) -> A,
) -> A {
  match self {
    Empty => init
    Red(l, k, v, r) | Black(l, k, v, r) => {
      let mut acc = init
      if k > lo {
        acc = l.range_fold(lo, hi, acc, f)
      }
      if k >= lo && k <= hi {
        acc = f(acc, k, v)
      }
      if k < hi {
        acc = r.range_fold(lo, hi, acc, f)
      }
      acc
    }
  }
}

pub fn[K, V] RbTree::size(self : RbTree[K, V]) -> Int {
  match self {
    Empty => 0
    Red(l, _, _, r) | Black(l, _, _, r) => 1 + l.size() + r.size()
  }
}

// Verify Red-Black tree invariants:
// 1. Root is Black or Empty
// 2. No Red node has a Red child
// 3. Every path from any node to Empty has identical black height
// 4. Keys are strictly ordered
// Returns black height, or aborts on violation.
pub fn[K : Compare, V] verify_rb_invariants(
  tree : RbTree[K, V],
) -> Int {
  match tree {
    Red(_, _, _, _) => abort("RB root must not be Red")
    _ => ()
  }
  fn check(
    n : RbTree[K, V],
    is_parent_red : Bool,
    min_k : K?,
    max_k : K?,
  ) -> Int {
    match n {
      Empty => 1
      Red(l, k, _, r) => {
        if is_parent_red {
          abort("RB invariant violated: Red-Red parent-child")
        }
        match min_k {
          Some(mk) => if k <= mk { abort("RB BST min order violated") }
          None => ()
        }
        match max_k {
          Some(xk) => if k >= xk { abort("RB BST max order violated") }
          None => ()
        }
        let bh_l = check(l, true, min_k, Some(k))
        let bh_r = check(r, true, Some(k), max_k)
        if bh_l != bh_r {
          abort("RB black height mismatch")
        }
        bh_l
      }
      Black(l, k, _, r) => {
        match min_k {
          Some(mk) => if k <= mk { abort("RB BST min order violated") }
          None => ()
        }
        match max_k {
          Some(xk) => if k >= xk { abort("RB BST max order violated") }
          None => ()
        }
        let bh_l = check(l, false, min_k, Some(k))
        let bh_r = check(r, false, Some(k), max_k)
        if bh_l != bh_r {
          abort("RB black height mismatch")
        }
        bh_l + 1
      }
    }
  }
  check(tree, false, None, None)
}
