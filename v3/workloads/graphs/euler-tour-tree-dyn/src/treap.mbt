// ============================================================================
// Randomized-Priority Implicit Treap with Parent Pointers & Lazy Subtree Add
// ============================================================================

let inf_i64 : Int64 = 4611686018427387903L

let neg_inf_i64 : Int64 = -4611686018427387903L

priv struct TreapNode {
  id : Int
  prio : UInt64
  is_vertex : Bool
  mut left : TreapNode?
  mut right : TreapNode?
  mut parent : TreapNode?
  mut size : Int
  mut vcount : Int
  mut val : Int64
  mut sum : Int64
  mut min_val : Int64
  mut max_val : Int64
  mut lazy_add : Int64
}

fn TreapNode::new(
  id : Int,
  prio : UInt64,
  is_vertex : Bool,
  val : Int64,
) -> TreapNode {
  {
    id,
    prio,
    is_vertex,
    left: None,
    right: None,
    parent: None,
    size: 1,
    vcount: if is_vertex {
      1
    } else {
      0
    },
    val,
    sum: if is_vertex {
      val
    } else {
      0L
    },
    min_val: if is_vertex {
      val
    } else {
      inf_i64
    },
    max_val: if is_vertex {
      val
    } else {
      neg_inf_i64
    },
    lazy_add: 0L,
  }
}

fn apply_add(node : TreapNode, delta : Int64) -> Unit {
  if delta == 0L {
    return
  }
  node.lazy_add = node.lazy_add + delta
  if node.is_vertex {
    node.val = node.val + delta
  }
  if node.vcount > 0 {
    node.sum = node.sum + node.vcount.to_int64() * delta
    node.min_val = node.min_val + delta
    node.max_val = node.max_val + delta
  }
}

fn push_down(node : TreapNode) -> Unit {
  let d = node.lazy_add
  if d != 0L {
    match node.left {
      Some(l) => apply_add(l, d)
      None => ()
    }
    match node.right {
      Some(r) => apply_add(r, d)
      None => ()
    }
    node.lazy_add = 0L
  }
}

fn pull_up(node : TreapNode) -> Unit {
  let mut sz = 1
  let mut vc = if node.is_vertex { 1 } else { 0 }
  let mut sm = if node.is_vertex { node.val } else { 0L }
  let mut mn = if node.is_vertex { node.val } else { inf_i64 }
  let mut mx = if node.is_vertex { node.val } else { neg_inf_i64 }

  match node.left {
    Some(l) => {
      l.parent = Some(node)
      sz = sz + l.size
      vc = vc + l.vcount
      sm = sm + l.sum
      if l.vcount > 0 {
        if l.min_val < mn {
          mn = l.min_val
        }
        if l.max_val > mx {
          mx = l.max_val
        }
      }
    }
    None => ()
  }

  match node.right {
    Some(r) => {
      r.parent = Some(node)
      sz = sz + r.size
      vc = vc + r.vcount
      sm = sm + r.sum
      if r.vcount > 0 {
        if r.min_val < mn {
          mn = r.min_val
        }
        if r.max_val > mx {
          mx = r.max_val
        }
      }
    }
    None => ()
  }

  node.size = sz
  node.vcount = vc
  node.sum = sm
  node.min_val = mn
  node.max_val = mx
}

fn node_size(opt : TreapNode?) -> Int {
  match opt {
    Some(n) => n.size
    None => 0
  }
}

fn merge_treap(a : TreapNode?, b : TreapNode?) -> TreapNode? {
  match (a, b) {
    (None, None) => None
    (Some(x), None) => {
      x.parent = None
      Some(x)
    }
    (None, Some(y)) => {
      y.parent = None
      Some(y)
    }
    (Some(x), Some(y)) =>
      if x.prio > y.prio {
        push_down(x)
        x.right = merge_treap(x.right, Some(y))
        pull_up(x)
        x.parent = None
        Some(x)
      } else {
        push_down(y)
        y.left = merge_treap(Some(x), y.left)
        pull_up(y)
        y.parent = None
        Some(y)
      }
  }
}

/// Splits `root` into `(left, right)` where `left` has `k` elements (0 <= k <= size).
fn split_treap(root : TreapNode?, k : Int) -> (TreapNode?, TreapNode?) {
  match root {
    None => (None, None)
    Some(t) => {
      push_down(t)
      let lsz = node_size(t.left)
      if k <= lsz {
        let (l1, l2) = split_treap(t.left, k)
        t.left = l2
        pull_up(t)
        match l1 {
          Some(x) => x.parent = None
          None => ()
        }
        t.parent = None
        (l1, Some(t))
      } else {
        let (r1, r2) = split_treap(t.right, k - lsz - 1)
        t.right = r1
        pull_up(t)
        match r2 {
          Some(x) => x.parent = None
          None => ()
        }
        t.parent = None
        (Some(t), r2)
      }
    }
  }
}

/// Pushes all lazy tags on the path from root down to `node`, and returns `(root, index_of_node)`.
fn expose_and_index(node : TreapNode) -> (TreapNode, Int) {
  let path : Array[TreapNode] = []
  let mut cur = node
  path.push(cur)
  while true {
    match cur.parent {
      Some(p) => {
        path.push(p)
        cur = p
      }
      None => break
    }
  }
  let root = path[path.length() - 1]
  for i = path.length() - 1; i >= 0; i = i - 1 {
    push_down(path[i])
  }

  let mut idx = node_size(node.left)
  let mut child = node
  while true {
    match child.parent {
      Some(p) => {
        match p.right {
          Some(pr) =>
            if pr.id == child.id {
              idx = idx + node_size(p.left) + 1
            }
          None => ()
        }
        child = p
      }
      None => break
    }
  }
  (root, idx)
}

fn find_treap_root(node : TreapNode) -> TreapNode {
  let mut cur = node
  while true {
    match cur.parent {
      Some(p) => cur = p
      None => break
    }
  }
  cur
}

/// Updates a single vertex node's value to `old + delta` and pulls aggregates up to the root.
fn add_single_node(node : TreapNode, delta : Int64) -> Unit {
  let (root, _) = expose_and_index(node)
  let _ = root
  node.val = node.val + delta
  let mut cur : TreapNode? = Some(node)
  while true {
    match cur {
      Some(c) => {
        pull_up(c)
        cur = c.parent
      }
      None => break
    }
  }
}

/// Rotates the cyclic treap sequence containing `node` so `node` becomes index 0.
fn rotate_to_front(node : TreapNode) -> TreapNode {
  let (root, idx) = expose_and_index(node)
  if idx == 0 {
    return root
  }
  let (left, right) = split_treap(Some(root), idx)
  match merge_treap(right, left) {
    Some(r) => r
    None => abort("rotate_to_front produced empty treap")
  }
}
