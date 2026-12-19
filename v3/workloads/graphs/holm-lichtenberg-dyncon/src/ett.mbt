// WasmGC Implicit-Key Treap Euler Tour Tree (ETT)
//
// Each tree in a spanning forest level F_i is maintained as a circular Euler
// tour stored in a balanced treap of WasmGC heap structs.
// Every node tracks:
//   - size           : total tour nodes in subtree
//   - v_count        : number of distinct vertices in subtree (for |T_u| <= |T_v|)
//   - sub_tree_inc   : whether any vertex in subtree has an incident level-i tree edge
//   - sub_nontree_inc: whether any vertex in subtree has an incident level-i non-tree edge

struct EttNode {
  id : Int
  u : Int
  v : Int
  is_vertex : Bool
  priority : Int
  mut size : Int
  mut v_count : Int
  mut has_tree_inc : Bool
  mut sub_tree_inc : Bool
  mut has_nontree_inc : Bool
  mut sub_nontree_inc : Bool
  mut left : EttNode?
  mut right : EttNode?
  mut parent : EttNode?
}

fn EttNode::new_vertex(id : Int, vertex : Int, priority : Int) -> EttNode {
  {
    id,
    u: vertex,
    v: vertex,
    is_vertex: true,
    priority,
    size: 1,
    v_count: 1,
    has_tree_inc: false,
    sub_tree_inc: false,
    has_nontree_inc: false,
    sub_nontree_inc: false,
    left: None,
    right: None,
    parent: None,
  }
}

fn EttNode::new_edge(id : Int, u : Int, v : Int, priority : Int) -> EttNode {
  {
    id,
    u,
    v,
    is_vertex: false,
    priority,
    size: 1,
    v_count: 0,
    has_tree_inc: false,
    sub_tree_inc: false,
    has_nontree_inc: false,
    sub_nontree_inc: false,
    left: None,
    right: None,
    parent: None,
  }
}

fn node_size(n : EttNode?) -> Int {
  match n {
    None => 0
    Some(x) => x.size
  }
}

fn node_v_count(n : EttNode?) -> Int {
  match n {
    None => 0
    Some(x) => x.v_count
  }
}

fn node_sub_tree(n : EttNode?) -> Bool {
  match n {
    None => false
    Some(x) => x.sub_tree_inc
  }
}

fn node_sub_nontree(n : EttNode?) -> Bool {
  match n {
    None => false
    Some(x) => x.sub_nontree_inc
  }
}

fn ett_pull(x : EttNode) -> Unit {
  let l = x.left
  let r = x.right
  x.size = 1 + node_size(l) + node_size(r)
  let self_vc = if x.is_vertex { 1 } else { 0 }
  x.v_count = self_vc + node_v_count(l) + node_v_count(r)
  x.sub_tree_inc = x.has_tree_inc || node_sub_tree(l) || node_sub_tree(r)
  x.sub_nontree_inc = x.has_nontree_inc || node_sub_nontree(l) || node_sub_nontree(r)
  match l {
    Some(ln) => ln.parent = Some(x)
    None => ()
  }
  match r {
    Some(rn) => rn.parent = Some(x)
    None => ()
  }
}

fn ett_merge(a : EttNode?, b : EttNode?) -> EttNode? {
  match (a, b) {
    (None, _) => {
      match b {
        Some(bn) => bn.parent = None
        None => ()
      }
      b
    }
    (_, None) => {
      match a {
        Some(an) => an.parent = None
        None => ()
      }
      a
    }
    (Some(an), Some(bn)) => {
      if an.priority > bn.priority {
        an.right = ett_merge(an.right, Some(bn))
        ett_pull(an)
        an.parent = None
        Some(an)
      } else {
        bn.left = ett_merge(Some(an), bn.left)
        ett_pull(bn)
        bn.parent = None
        Some(bn)
      }
    }
  }
}

fn ett_split(root : EttNode?, k : Int) -> (EttNode?, EttNode?) {
  match root {
    None => (None, None)
    Some(x) => {
      let lsz = node_size(x.left)
      if k <= lsz {
        let (ll, lr) = ett_split(x.left, k)
        x.left = lr
        ett_pull(x)
        x.parent = None
        match ll {
          Some(ln) => ln.parent = None
          None => ()
        }
        (ll, Some(x))
      } else {
        let (rl, rr) = ett_split(x.right, k - lsz - 1)
        x.right = rl
        ett_pull(x)
        x.parent = None
        match rr {
          Some(rn) => rn.parent = None
          None => ()
        }
        (Some(x), rr)
      }
    }
  }
}

fn ett_root_and_rank(x : EttNode) -> (EttNode, Int) {
  let mut cur = x
  let mut rank = node_size(cur.left)
  while true {
    match cur.parent {
      None => break
      Some(p) => {
        match p.right {
          Some(pr) => {
            if pr.id == cur.id {
              rank = rank + node_size(p.left) + 1
            }
          }
          None => ()
        }
        cur = p
      }
    }
  }
  (cur, rank)
}

fn ett_root(x : EttNode) -> EttNode {
  let mut cur = x
  while true {
    match cur.parent {
      None => break
      Some(p) => cur = p
    }
  }
  cur
}

fn ett_reroot(v_node : EttNode) -> EttNode? {
  let (root, idx) = ett_root_and_rank(v_node)
  if idx == 0 {
    return Some(root)
  }
  let (left_part, right_part) = ett_split(Some(root), idx)
  ett_merge(right_part, left_part)
}

struct EttForest {
  n : Int
  v_nodes : Array[EttNode]
  rng : Rng
  mut next_id : Int
}

fn EttForest::new(n : Int, seed : UInt64) -> EttForest {
  let rng = Rng::new(seed)
  let v_nodes : Array[EttNode] = Array::new(capacity=n)
  for i = 0; i < n; i = i + 1 {
    v_nodes.push(EttNode::new_vertex(i, i, rng.next_priority()))
  }
  { n, v_nodes, rng, next_id: n }
}

fn EttForest::connected(self : EttForest, u : Int, v : Int) -> Bool {
  if u == v {
    return true
  }
  let ru = ett_root(self.v_nodes[u])
  let rv = ett_root(self.v_nodes[v])
  ru.id == rv.id
}

fn EttForest::component_size(self : EttForest, u : Int) -> Int {
  ett_root(self.v_nodes[u]).v_count
}

fn EttForest::update_vertex_flags(
  self : EttForest,
  u : Int,
  has_tree : Bool,
  has_nontree : Bool,
) -> Unit {
  let vn = self.v_nodes[u]
  if vn.has_tree_inc == has_tree && vn.has_nontree_inc == has_nontree {
    return
  }
  vn.has_tree_inc = has_tree
  vn.has_nontree_inc = has_nontree
  let mut cur : EttNode? = Some(vn)
  while true {
    match cur {
      None => break
      Some(x) => {
        ett_pull(x)
        cur = x.parent
      }
    }
  }
}

fn EttForest::link(self : EttForest, u : Int, v : Int) -> (EttNode, EttNode) {
  let id1 = self.next_id
  let id2 = id1 + 1
  self.next_id = id2 + 1
  let e_uv = EttNode::new_edge(id1, u, v, self.rng.next_priority())
  let e_vu = EttNode::new_edge(id2, v, u, self.rng.next_priority())
  let tu = ett_reroot(self.v_nodes[u])
  let tv = ett_reroot(self.v_nodes[v])
  let p1 = ett_merge(tu, Some(e_uv))
  let p2 = ett_merge(tv, Some(e_vu))
  let _ = ett_merge(p1, p2)
  (e_uv, e_vu)
}

fn EttForest::cut(self : EttForest, e_uv : EttNode, e_vu : EttNode) -> Unit {
  let _ = self.n
  let (root, r1) = ett_root_and_rank(e_uv)
  let (root2, r2) = ett_root_and_rank(e_vu)
  if root.id != root2.id {
    abort("ETT cut invariant violated: half-edges in different trees")
  }
  let (p1, p2) = if r1 < r2 { (r1, r2) } else { (r2, r1) }
  // Split into [0..p1-1], [p1], [p1+1..p2-1], [p2], [p2+1..end]
  let (a, rest1) = ett_split(Some(root), p1)
  let (_, rest2) = ett_split(rest1, 1)
  let (b, rest3) = ett_split(rest2, p2 - p1 - 1)
  let (_, c) = ett_split(rest3, 1)
  // Rejoin outer tour segments A + C; inner segment B is already a standalone tour
  let _ = ett_merge(a, c)
  match b {
    Some(bn) => bn.parent = None
    None => ()
  }
  e_uv.left = None
  e_uv.right = None
  e_uv.parent = None
  e_vu.left = None
  e_vu.right = None
  e_vu.parent = None
}

fn EttForest::find_tree_marked_vertex(self : EttForest, u : Int) -> Int {
  let root = ett_root(self.v_nodes[u])
  if !root.sub_tree_inc {
    return -1
  }
  let mut cur = root
  while true {
    if cur.has_tree_inc {
      return cur.u
    }
    match cur.left {
      Some(ln) => {
        if ln.sub_tree_inc {
          cur = ln
          continue
        }
      }
      None => ()
    }
    match cur.right {
      Some(rn) => {
        if rn.sub_tree_inc {
          cur = rn
          continue
        }
      }
      None => ()
    }
    abort("ETT sub_tree_inc invariant corrupted")
  }
  -1
}

fn EttForest::find_nontree_marked_vertex(self : EttForest, u : Int) -> Int {
  let root = ett_root(self.v_nodes[u])
  if !root.sub_nontree_inc {
    return -1
  }
  let mut cur = root
  while true {
    if cur.has_nontree_inc {
      return cur.u
    }
    match cur.left {
      Some(ln) => {
        if ln.sub_nontree_inc {
          cur = ln
          continue
        }
      }
      None => ()
    }
    match cur.right {
      Some(rn) => {
        if rn.sub_nontree_inc {
          cur = rn
          continue
        }
      }
      None => ()
    }
    abort("ETT sub_nontree_inc invariant corrupted")
  }
  -1
}
