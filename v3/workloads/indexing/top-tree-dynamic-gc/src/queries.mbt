// Path, Diameter, Weighted 1-Median (Center), and Path-Median Queries on Alstrup Top Tree

pub struct PathStats {
  len : Int64
  sum_weights : Int64
  max_edge : Int64
  diam : Int64
}

pub fn TopTreeForest::query_path(
  self : TopTreeForest,
  u_idx : Int,
  v_idx : Int,
) -> PathStats raise TopTreeError {
  let u = self.verts[u_idx]
  let v = self.verts[v_idx]
  if !expose_path(u, v) {
    raise DisconnectedNodes(u_idx, v_idx)
  }
  let m = v.metrics
  {
    len: m.path_len,
    sum_weights: m.path_sum,
    max_edge: m.path_max_edge,
    diam: m.diam,
  }
}

pub fn TopTreeForest::query_diameter(self : TopTreeForest, v_idx : Int) -> Int64 {
  let v = self.verts[v_idx]
  make_root(v)
  v.metrics.diam
}

// Weighted 1-Median (Centroid) search descending through Compress & Rake clusters!
fn select_heavy_rake(r : RakeNode, half : Int64) -> TTNode? {
  if r.payload.metrics.total_weight > half {
    return Some(r.payload)
  }
  match r.left {
    Some(lc) => {
      if lc.total_weight > half {
        match select_heavy_rake(lc, half) {
          Some(found) => return Some(found)
          None => ()
        }
      }
    }
    None => ()
  }
  match r.right {
    Some(rc) => {
      if rc.total_weight > half {
        return select_heavy_rake(rc, half)
      }
    }
    None => ()
  }
  None
}

pub fn TopTreeForest::query_weighted_center(
  self : TopTreeForest,
  v_idx : Int,
) -> Int {
  let v = self.verts[v_idx]
  make_root(v)
  let total_w = v.metrics.total_weight
  if total_w <= 0L {
    return v_idx
  }
  let half = total_w / 2L

  let mut cur = v
  let mut best_vertex = v.id
  let mut upper_w = 0L

  while true {
    push_down(cur)
    let left_w = match cur.left {
      Some(l) => l.metrics.total_weight
      None => 0L
    }
    let right_w = match cur.right {
      Some(r) => r.metrics.total_weight
      None => 0L
    }
    if upper_w + left_w > half {
      match cur.left {
        Some(l) => {
          cur = l
          continue
        }
        None => ()
      }
    }
    if right_w > half {
      match cur.right {
        Some(r) => {
          upper_w += left_w + (if cur.is_edge { 0L } else { cur.val }) + (match cur.rake {
            Some(rk) => rk.total_weight
            None => 0L
          })
          cur = r
          continue
        }
        None => ()
      }
    }
    match cur.rake {
      Some(rk) => {
        if rk.total_weight > half {
          match select_heavy_rake(rk, half) {
            Some(branch) => {
              cur = branch
              upper_w = 0L
              continue
            }
            None => ()
          }
        }
      }
      None => ()
    }
    if !cur.is_edge {
      best_vertex = cur.id
    } else {
      // If centroid lands on an edge node, step to whichever adjacent side has more weight
      match cur.left {
        Some(l) => {
          cur = l
          continue
        }
        None => ()
      }
    }
    break
  }
  let _ = access(self.verts[best_vertex])
  best_vertex
}

// Finds the vertex on exposed path u..v closest to the path midpoint (path_len / 2)
pub fn TopTreeForest::query_path_median(
  self : TopTreeForest,
  u_idx : Int,
  v_idx : Int,
) -> (Int, Int64) raise TopTreeError {
  let u = self.verts[u_idx]
  let v = self.verts[v_idx]
  if !expose_path(u, v) {
    raise DisconnectedNodes(u_idx, v_idx)
  }
  let total_len = v.metrics.path_len
  let target = total_len / 2L

  let mut cur = v
  let mut prefix_len = 0L
  let mut found_id = u_idx
  let mut found_pos = 0L

  while true {
    push_down(cur)
    let left_len = match cur.left {
      Some(l) => l.metrics.path_len
      None => 0L
    }
    if prefix_len + left_len > target {
      match cur.left {
        Some(l) => {
          cur = l
          continue
        }
        None => ()
      }
    }
    let self_end = prefix_len + left_len + (if cur.is_edge { cur.val } else { 0L })
    if !cur.is_edge {
      found_id = cur.id
      found_pos = self_end
      if self_end >= target {
        break
      }
    } else if self_end >= target {
      // Landed inside edge `cur`: pick right vertex (next on path)
      found_pos = self_end
      match cur.right {
        Some(r) => {
          let mut rr = r
          while true {
            push_down(rr)
            match rr.left {
              Some(rl) => rr = rl
              None => break
            }
          }
          if !rr.is_edge {
            found_id = rr.id
          }
        }
        None => ()
      }
      break
    }
    match cur.right {
      Some(r) => {
        prefix_len = self_end
        cur = r
      }
      None => break
    }
  }
  splay(cur)
  (found_id, found_pos)
}

pub fn TopTreeForest::add_path_weight(
  self : TopTreeForest,
  u_idx : Int,
  v_idx : Int,
  delta : Int64,
) -> Unit raise TopTreeError {
  let u = self.verts[u_idx]
  let v = self.verts[v_idx]
  if !expose_path(u, v) {
    raise DisconnectedNodes(u_idx, v_idx)
  }
  apply_add(v, delta)
  // Re-pull along path root after lazy edge update
  pull_up(v)
}
