// WasmGC Rake & Compress Cluster objects for Alstrup / Tarjan-Werneck Top Tree

pub suberror TopTreeError {
  DisconnectedNodes(Int, Int)
  AlreadyConnected(Int, Int)
  EdgeNotFound(Int, Int)
}

pub struct ClusterMetrics {
  path_len : Int64
  path_sum : Int64 // sum of vertex weights on solid path
  path_max_edge : Int64
  total_weight : Int64 // total vertex weight in cluster (path + raked subtrees)
  max_up : Int64
  max_down : Int64
  diam : Int64
}

pub fn ClusterMetrics::empty() -> ClusterMetrics {
  {
    path_len: 0L,
    path_sum: 0L,
    path_max_edge: 0L,
    total_weight: 0L,
    max_up: 0L,
    max_down: 0L,
    diam: 0L,
  }
}

pub fn max64(a : Int64, b : Int64) -> Int64 {
  if a >= b { a } else { b }
}

// Rake cluster node (binary WasmGC treap/splay node of dashed point-clusters at a vertex)
pub struct RakeNode {
  key_id : Int
  mut left : RakeNode?
  mut right : RakeNode?
  payload : TTNode // root of the dashed Compress cluster hanging off parent
  mut best_depth1 : Int64
  mut best_depth2 : Int64
  mut best_diam : Int64
  mut total_weight : Int64
  mut size : Int
}

// Compress cluster node (represents a vertex or edge in the Top Tree)
pub struct TTNode {
  id : Int
  is_edge : Bool
  mut val : Int64 // edge length if is_edge, else vertex weight
  mut path_edge_count : Int
  mut lazy_add : Int64 // lazy additive weight on solid-path edges
  mut rev : Bool
  mut parent : TTNode?
  mut left : TTNode?
  mut right : TTNode?
  mut rake : RakeNode?
  mut metrics : ClusterMetrics
}

pub fn TTNode::new_vertex(id : Int, weight : Int64) -> TTNode {
  {
    id,
    is_edge: false,
    val: weight,
    path_edge_count: 0,
    lazy_add: 0L,
    rev: false,
    parent: None,
    left: None,
    right: None,
    rake: None,
    metrics: {
      path_len: 0L,
      path_sum: weight,
      path_max_edge: 0L,
      total_weight: weight,
      max_up: 0L,
      max_down: 0L,
      diam: 0L,
    },
  }
}

pub fn TTNode::new_edge(id : Int, length : Int64) -> TTNode {
  {
    id,
    is_edge: true,
    val: length,
    path_edge_count: 1,
    lazy_add: 0L,
    rev: false,
    parent: None,
    left: None,
    right: None,
    rake: None,
    metrics: {
      path_len: length,
      path_sum: 0L,
      path_max_edge: length,
      total_weight: 0L,
      max_up: length,
      max_down: length,
      diam: length,
    },
  }
}

// Combine two sequential path clusters A (upper) and B (lower) via Compress
pub fn compress_join(a : ClusterMetrics, b : ClusterMetrics) -> ClusterMetrics {
  let path_len = a.path_len + b.path_len
  let path_sum = a.path_sum + b.path_sum
  let path_max_edge = max64(a.path_max_edge, b.path_max_edge)
  let total_weight = a.total_weight + b.total_weight
  let max_up = max64(a.max_up, a.path_len + b.max_up)
  let max_down = max64(b.max_down, b.path_len + a.max_down)
  let cross = a.max_down + b.max_up
  let diam = max64(max64(a.diam, b.diam), cross)
  { path_len, path_sum, path_max_edge, total_weight, max_up, max_down, diam }
}

fn update_top2(d1 : Int64, d2 : Int64, cand : Int64) -> (Int64, Int64) {
  if cand >= d1 {
    (cand, d1)
  } else if cand >= d2 {
    (d1, cand)
  } else {
    (d1, d2)
  }
}

pub fn rake_pull(r : RakeNode) -> Unit {
  let pm = r.payload.metrics
  let mut d1 = pm.max_up
  let mut d2 = 0L
  let mut diam = pm.diam
  let mut tw = pm.total_weight
  let mut sz = 1

  match r.left {
    Some(lc) => {
      let (nd1, nd2) = update_top2(d1, d2, lc.best_depth1)
      let (nd1b, nd2b) = update_top2(nd1, nd2, lc.best_depth2)
      d1 = nd1b
      d2 = nd2b
      diam = max64(diam, lc.best_diam)
      tw += lc.total_weight
      sz += lc.size
    }
    None => ()
  }
  match r.right {
    Some(rc) => {
      let (nd1, nd2) = update_top2(d1, d2, rc.best_depth1)
      let (nd1b, nd2b) = update_top2(nd1, nd2, rc.best_depth2)
      d1 = nd1b
      d2 = nd2b
      diam = max64(diam, rc.best_diam)
      tw += rc.total_weight
      sz += rc.size
    }
    None => ()
  }
  r.best_depth1 = d1
  r.best_depth2 = d2
  r.best_diam = max64(diam, d1 + d2)
  r.total_weight = tw
  r.size = sz
}

// Persistent balanced BST (by key_id) for Rake clusters at a vertex
pub fn rake_insert(root : RakeNode?, child : TTNode) -> RakeNode {
  match root {
    None => {
      let n : RakeNode = {
        key_id: child.id,
        left: None,
        right: None,
        payload: child,
        best_depth1: child.metrics.max_up,
        best_depth2: 0L,
        best_diam: child.metrics.diam,
        total_weight: child.metrics.total_weight,
        size: 1,
      }
      n
    }
    Some(r) => {
      if child.id < r.key_id {
        r.left = Some(rake_insert(r.left, child))
      } else if child.id > r.key_id {
        r.right = Some(rake_insert(r.right, child))
      }
      rake_pull(r)
      r
    }
  }
}

fn rake_detach_min(r : RakeNode) -> (RakeNode, RakeNode?) {
  match r.left {
    None => (r, r.right)
    Some(lc) => {
      let (m, nl) = rake_detach_min(lc)
      r.left = nl
      rake_pull(r)
      (m, Some(r))
    }
  }
}

pub fn rake_remove(root : RakeNode?, key_id : Int) -> RakeNode? {
  match root {
    None => None
    Some(r) => {
      if key_id < r.key_id {
        r.left = rake_remove(r.left, key_id)
        rake_pull(r)
        Some(r)
      } else if key_id > r.key_id {
        r.right = rake_remove(r.right, key_id)
        rake_pull(r)
        Some(r)
      } else {
        match (r.left, r.right) {
          (None, rt) => rt
          (lt, None) => lt
          (Some(_), Some(rt)) => {
            let (succ, nrt) = rake_detach_min(rt)
            succ.left = r.left
            succ.right = nrt
            rake_pull(succ)
            Some(succ)
          }
        }
      }
    }
  }
}
