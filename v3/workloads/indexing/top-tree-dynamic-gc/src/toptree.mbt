// Self-Adjusting Alstrup Top Tree engine (Splay + Rake + Compress on WasmGC)

pub struct EdgeRecord {
  u : Int
  v : Int
  edge_node : TTNode
  mut active : Bool
}

pub struct TopTreeForest {
  verts : Array[TTNode]
  edges : Array[EdgeRecord]
  mut next_edge_id : Int
}

pub fn TopTreeForest::new(weights : Array[Int64]) -> TopTreeForest {
  let verts : Array[TTNode] = Array(capacity=weights.length())
  for i = 0; i < weights.length(); i = i + 1 {
    verts.push(TTNode::new_vertex(i, weights[i]))
  }
  { verts, edges: Array(), next_edge_id: weights.length() }
}

fn is_root(x : TTNode) -> Bool {
  match x.parent {
    None => true
    Some(p) => {
      let is_l = match p.left {
        Some(l) => l.id == x.id
        None => false
      }
      let is_r = match p.right {
        Some(r) => r.id == x.id
        None => false
      }
      !is_l && !is_r
    }
  }
}

fn apply_rev(x : TTNode) -> Unit {
  x.rev = !x.rev
  let tmp = x.left
  x.left = x.right
  x.right = tmp
  let m = x.metrics
  x.metrics = {
    path_len: m.path_len,
    path_sum: m.path_sum,
    path_max_edge: m.path_max_edge,
    total_weight: m.total_weight,
    max_up: m.max_down,
    max_down: m.max_up,
    diam: m.diam,
  }
}

fn apply_add(x : TTNode, delta : Int64) -> Unit {
  if delta == 0L {
    return
  }
  x.lazy_add += delta
  if x.is_edge {
    x.val += delta
  }
  let m = x.metrics
  let cnt = x.path_edge_count.to_int64()
  let new_len = m.path_len + cnt * delta
  let new_max = if x.path_edge_count > 0 { m.path_max_edge + delta } else { 0L }
  // Path edge delta updates path length/max; full tree diameter recalculated on pull when exposed
  x.metrics = {
    path_len: new_len,
    path_sum: m.path_sum,
    path_max_edge: new_max,
    total_weight: m.total_weight,
    max_up: if x.path_edge_count > 0 { m.max_up + delta } else { m.max_up },
    max_down: if x.path_edge_count > 0 { m.max_down + delta } else { m.max_down },
    diam: if x.path_edge_count > 0 { m.diam + delta } else { m.diam },
  }
}

fn push_down(x : TTNode) -> Unit {
  if x.rev {
    match x.left {
      Some(l) => apply_rev(l)
      None => ()
    }
    match x.right {
      Some(r) => apply_rev(r)
      None => ()
    }
    x.rev = false
  }
  if x.lazy_add != 0L {
    let d = x.lazy_add
    match x.left {
      Some(l) => apply_add(l, d)
      None => ()
    }
    match x.right {
      Some(r) => apply_add(r, d)
      None => ()
    }
    x.lazy_add = 0L
  }
}

pub fn pull_up(x : TTNode) -> Unit {
  // Base metrics of `x` combined with its Rake cluster
  let mut ec = if x.is_edge { 1 } else { 0 }
  let mid : ClusterMetrics = match x.rake {
    None => {
      if x.is_edge {
        {
          path_len: x.val,
          path_sum: 0L,
          path_max_edge: x.val,
          total_weight: 0L,
          max_up: x.val,
          max_down: x.val,
          diam: x.val,
        }
      } else {
        {
          path_len: 0L,
          path_sum: x.val,
          path_max_edge: 0L,
          total_weight: x.val,
          max_up: 0L,
          max_down: 0L,
          diam: 0L,
        }
      }
    }
    Some(rk) => {
      let d1 = rk.best_depth1
      let d_rk = rk.best_diam
      if x.is_edge {
        {
          path_len: x.val,
          path_sum: 0L,
          path_max_edge: x.val,
          total_weight: rk.total_weight,
          max_up: x.val + d1,
          max_down: d1,
          diam: max64(x.val + d1, d_rk),
        }
      } else {
        {
          path_len: 0L,
          path_sum: x.val,
          path_max_edge: 0L,
          total_weight: x.val + rk.total_weight,
          max_up: d1,
          max_down: d1,
          diam: d_rk,
        }
      }
    }
  }

  let mut cur = mid
  match x.left {
    Some(l) => {
      ec += l.path_edge_count
      cur = compress_join(l.metrics, cur)
    }
    None => ()
  }
  match x.right {
    Some(r) => {
      ec += r.path_edge_count
      cur = compress_join(cur, r.metrics)
    }
    None => ()
  }
  x.path_edge_count = ec
  x.metrics = cur
}

fn push_chain(x : TTNode) -> Unit {
  if !is_root(x) {
    match x.parent {
      Some(p) => push_chain(p)
      None => ()
    }
  }
  push_down(x)
}

fn rotate(x : TTNode) -> Unit {
  let p = match x.parent {
    Some(pp) => pp
    None => return
  }
  let g = p.parent
  let is_left_child = match p.left {
    Some(l) => l.id == x.id
    None => false
  }

  if !is_root(p) {
    match g {
      Some(gp) => {
        let p_is_left = match gp.left {
          Some(gl) => gl.id == p.id
          None => false
        }
        if p_is_left {
          gp.left = Some(x)
        } else {
          gp.right = Some(x)
        }
      }
      None => ()
    }
  }
  x.parent = g

  if is_left_child {
    p.left = x.right
    match x.right {
      Some(xr) => xr.parent = Some(p)
      None => ()
    }
    x.right = Some(p)
    p.parent = Some(x)
  } else {
    p.right = x.left
    match x.left {
      Some(xl) => xl.parent = Some(p)
      None => ()
    }
    x.left = Some(p)
    p.parent = Some(x)
  }
  pull_up(p)
  pull_up(x)
}

pub fn splay(x : TTNode) -> Unit {
  let mut r = x
  while !is_root(r) {
    match r.parent {
      Some(p) => r = p
      None => break
    }
  }
  let dashed_par = r.parent
  let root_changed = r.id != x.id
  if root_changed {
    match dashed_par {
      Some(dp) => dp.rake = rake_remove(dp.rake, r.id)
      None => ()
    }
  }
  push_chain(x)
  while !is_root(x) {
    let p = match x.parent {
      Some(pp) => pp
      None => break
    }
    if !is_root(p) {
      let gp = match p.parent {
        Some(gpp) => gpp
        None => break
      }
      let x_left = match p.left {
        Some(l) => l.id == x.id
        None => false
      }
      let p_left = match gp.left {
        Some(gl) => gl.id == p.id
        None => false
      }
      if x_left == p_left {
        rotate(p)
      } else {
        rotate(x)
      }
    }
    rotate(x)
  }
  if root_changed {
    match dashed_par {
      Some(dp) => dp.rake = Some(rake_insert(dp.rake, x))
      None => ()
    }
  }
}

pub fn access(x : TTNode) -> TTNode {
  let mut last : TTNode? = None
  let mut curr : TTNode? = Some(x)
  while true {
    match curr {
      None => break
      Some(c) => {
        splay(c)
        // Old right child becomes dashed -> move into `c.rake`
        match c.right {
          Some(old_r) => {
            c.rake = Some(rake_insert(c.rake, old_r))
          }
          None => ()
        }
        // New preferred child `last` leaves `c.rake` -> becomes `c.right`
        match last {
          Some(nl) => {
            c.rake = rake_remove(c.rake, nl.id)
          }
          None => ()
        }
        c.right = last
        pull_up(c)
        last = Some(c)
        curr = c.parent
      }
    }
  }
  splay(x)
  match last {
    Some(l) => l
    None => x
  }
}

pub fn make_root(x : TTNode) -> Unit {
  let _ = access(x)
  apply_rev(x)
}

pub fn find_root(x : TTNode) -> TTNode {
  let _ = access(x)
  let mut cur = x
  push_down(cur)
  while true {
    match cur.left {
      Some(l) => {
        cur = l
        push_down(cur)
      }
      None => break
    }
  }
  splay(cur)
  cur
}

pub fn expose_path(u : TTNode, v : TTNode) -> Bool {
  make_root(u)
  let _ = access(v)
  find_root(v).id == u.id
}

fn link_nodes(child : TTNode, par : TTNode) -> Unit {
  make_root(child)
  let _ = access(par)
  child.parent = Some(par)
  par.rake = Some(rake_insert(par.rake, child))
  pull_up(par)
}

fn cut_nodes(u : TTNode, v : TTNode) -> Unit {
  make_root(u)
  let _ = access(v)
  match v.left {
    Some(l) => {
      if l.id == u.id {
        l.parent = None
        v.left = None
        pull_up(v)
        return
      }
    }
    None => ()
  }
  // Fallback if u was raked
  v.rake = rake_remove(v.rake, u.id)
  u.parent = None
  pull_up(v)
}

pub fn TopTreeForest::link(
  self : TopTreeForest,
  u_idx : Int,
  v_idx : Int,
  weight : Int64,
) -> Int raise TopTreeError {
  let u = self.verts[u_idx]
  let v = self.verts[v_idx]
  if find_root(u).id == find_root(v).id {
    raise AlreadyConnected(u_idx, v_idx)
  }
  let eid = self.next_edge_id
  self.next_edge_id += 1
  let e = TTNode::new_edge(eid, weight)
  link_nodes(u, e)
  link_nodes(e, v)
  let rec_idx = self.edges.length()
  self.edges.push({ u: u_idx, v: v_idx, edge_node: e, active: true })
  rec_idx
}

pub fn TopTreeForest::cut_edge(
  self : TopTreeForest,
  rec_idx : Int,
) -> Unit raise TopTreeError {
  let rec = self.edges[rec_idx]
  if !rec.active {
    raise EdgeNotFound(rec.u, rec.v)
  }
  let u = self.verts[rec.u]
  let v = self.verts[rec.v]
  let e = rec.edge_node
  cut_nodes(u, e)
  cut_nodes(e, v)
  rec.active = false
}

pub fn TopTreeForest::update_edge_weight(
  self : TopTreeForest,
  rec_idx : Int,
  new_weight : Int64,
) -> Unit raise TopTreeError {
  let rec = self.edges[rec_idx]
  if !rec.active {
    raise EdgeNotFound(rec.u, rec.v)
  }
  let e = rec.edge_node
  let _ = access(e)
  e.val = new_weight
  pull_up(e)
}
