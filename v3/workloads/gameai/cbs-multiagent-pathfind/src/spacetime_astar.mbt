///|
#derive(Eq)
pub enum ConstraintKind {
  Vertex(Int, Int)          // (cell, time)
  Edge(Int, Int, Int)       // (from_cell, to_cell, arrival_time)
}

///|
#derive(Eq)
pub struct Constraint {
  agent : Int
  kind : ConstraintKind
}

///|
pub struct CatTable {
  // Flattened occupancy counts: time * num_cells + cell (up to max_t)
  num_cells : Int
  max_t : Int
  vertex_occ : Array[Int]
  edge_keys : @hashmap.HashMap[Int64, Int]
}

///|
pub fn CatTable::build(
  num_cells : Int,
  paths : Array[Array[Int]],
  skip_agent : Int,
) -> CatTable {
  let mut max_len = 1
  for a = 0; a < paths.length(); a = a + 1 {
    if paths[a].length() > max_len {
      max_len = paths[a].length()
    }
  }
  let max_t = max_len + 8
  let vertex_occ = Array::make(max_t * num_cells, 0)
  let edge_keys : @hashmap.HashMap[Int64, Int] = @hashmap.HashMap::from_array(
    [],
    capacity=256,
  )

  for a = 0; a < paths.length(); a = a + 1 {
    if a == skip_agent {
      continue
    }
    let p = paths[a]
    if p.is_empty() {
      continue
    }
    let plen = p.length()
    for t = 0; t < max_t; t = t + 1 {
      let c = if t < plen { p[t] } else { p[plen - 1] }
      vertex_occ[t * num_cells + c] = vertex_occ[t * num_cells + c] + 1
      if t > 0 && t < plen {
        let prev = p[t - 1]
        if prev != c {
          let ek = (t.to_int64() << 32) |
            (prev.to_int64() << 16) |
            c.to_int64()
          edge_keys.set(ek, edge_keys.get_or_default(ek, 0) + 1)
        }
      }
    }
  }
  { num_cells, max_t, vertex_occ, edge_keys }
}

///|
fn CatTable::vertex_conflicts(self : CatTable, cell : Int, t : Int) -> Int {
  let ct = if t < self.max_t { t } else { self.max_t - 1 }
  self.vertex_occ[ct * self.num_cells + cell]
}

///|
fn CatTable::edge_conflicts(
  self : CatTable,
  from_cell : Int,
  to_cell : Int,
  t : Int,
) -> Int {
  if from_cell == to_cell {
    return 0
  }
  // Opposite-direction swap check
  let ek = (t.to_int64() << 32) |
    (to_cell.to_int64() << 16) |
    from_cell.to_int64()
  self.edge_keys.get_or_default(ek, 0)
}

///|
struct AStarNode {
  f : Int
  cat_hits : Int
  g : Int
  cell : Int
  t : Int
  rec_idx : Int
}

///|
impl Eq for AStarNode with equal(self, other) {
  self.f == other.f &&
  self.cat_hits == other.cat_hits &&
  self.g == other.g &&
  self.rec_idx == other.rec_idx
}

///|
impl Compare for AStarNode with compare(self, other) {
  // Min-heap via reversed comparison for PriorityQueue
  if self.f != other.f {
    return other.f.compare(self.f)
  }
  if self.cat_hits != other.cat_hits {
    return other.cat_hits.compare(self.cat_hits)
  }
  if self.g != other.g {
    return self.g.compare(other.g) // prefer higher g (closer to goal)
  }
  other.rec_idx.compare(self.rec_idx)
}

///|
struct PathRec {
  cell : Int
  parent : Int
}

///|
fn is_constrained(
  constraints : Array[Constraint],
  agent : Int,
  from_cell : Int,
  to_cell : Int,
  t : Int,
) -> Bool {
  for i = 0; i < constraints.length(); i = i + 1 {
    let c = constraints[i]
    if c.agent != agent {
      continue
    }
    match c.kind {
      Vertex(vc, vt) => if vc == to_cell && vt == t { return true }
      Edge(ec1, ec2, et) =>
        if ec1 == from_cell && ec2 == to_cell && et == t {
          return true
        }
    }
  }
  false
}

///|
pub fn spacetime_astar(
  grid : GridMap,
  agent : Int,
  constraints : Array[Constraint],
  cat : CatTable,
) -> Array[Int]? {
  let start = grid.tasks[agent].start
  let goal = grid.tasks[agent].goal
  let h_tab = grid.h_tables[agent]

  // Must not remain on goal earlier than any vertex constraint on the goal itself
  let mut min_goal_t = 0
  let mut max_c_t = 0
  for i = 0; i < constraints.length(); i = i + 1 {
    let c = constraints[i]
    if c.agent != agent {
      continue
    }
    match c.kind {
      Vertex(vc, vt) => {
        if vt > max_c_t {
          max_c_t = vt
        }
        if vc == goal && vt >= min_goal_t {
          min_goal_t = vt + 1
        }
      }
      Edge(_, _, et) => if et > max_c_t { max_c_t = et }
    }
  }

  let max_t = h_tab[start] + max_c_t + 36
  let recs : Array[PathRec] = [{ cell: start, parent: -1 }]
  let pq : @priority_queue.PriorityQueue[AStarNode] = @priority_queue.from_array(
    [],
  )
  let visited : @hashmap.HashMap[Int64, Int] = @hashmap.HashMap::from_array(
    [],
    capacity=512,
  )

  let h0 = h_tab[start]
  pq.push({ f: h0, cat_hits: 0, g: 0, cell: start, t: 0, rec_idx: 0 })
  visited.set(start.to_int64(), 0)

  let dx = [0, 1, -1, 0, 0] // index 0 = wait
  let dy = [0, 0, 0, 1, -1]
  let mut expansions = 0

  while pq.pop() is Some(cur) {
    if cur.cell == goal && cur.t >= min_goal_t {
      let rev : Array[Int] = []
      let mut walk = cur.rec_idx
      while walk >= 0 {
        rev.push(recs[walk].cell)
        walk = recs[walk].parent
      }
      rev.rev_in_place()
      return Some(rev)
    }

    expansions = expansions + 1
    if cur.t >= max_t || expansions > 18000 {
      continue
    }

    let nt = cur.t + 1
    let cx = cur.cell % grid.width
    let cy = cur.cell / grid.width

    for k = 0; k < 5; k = k + 1 {
      let nx = cx + dx[k]
      let ny = cy + dy[k]
      if !grid.is_free(nx, ny) {
        continue
      }
      let ncell = ny * grid.width + nx
      if is_constrained(constraints, agent, cur.cell, ncell, nt) {
        continue
      }

      let state_key = (nt.to_int64() << 20) | ncell.to_int64()
      let ncat = cur.cat_hits +
        cat.vertex_conflicts(ncell, nt) +
        cat.edge_conflicts(cur.cell, ncell, nt)

      let prev_cat = visited.get_or_default(state_key, 1000000)
      if ncat >= prev_cat {
        continue
      }
      visited.set(state_key, ncat)

      let ng = cur.g + 1
      let nh = h_tab[ncell]
      let nf = ng + nh
      if nf > max_t {
        continue
      }
      let ridx = recs.length()
      recs.push({ cell: ncell, parent: cur.rec_idx })
      pq.push({ f: nf, cat_hits: ncat, g: ng, cell: ncell, t: nt, rec_idx: ridx })
    }
  }
  None
}

///|
/// Compute per-timestep MDD layer width for an agent's optimal cost,
/// used by ICBS to classify conflicts as Cardinal / Semi-Cardinal / Non-Cardinal.
pub fn compute_mdd_widths(
  grid : GridMap,
  agent : Int,
  constraints : Array[Constraint],
  opt_cost : Int,
) -> Array[Int] {
  let start = grid.tasks[agent].start
  let goal = grid.tasks[agent].goal
  let h_tab = grid.h_tables[agent]
  let widths = Array::make(opt_cost + 1, 0)
  if opt_cost <= 0 {
    return widths
  }

  // Forward reachability pruned by f = t + h(cell) <= opt_cost
  let mut layer : Array[Int] = [start]
  widths[0] = 1
  let dx = [0, 1, -1, 0, 0]
  let dy = [0, 0, 0, 1, -1]
  let seen : @hashmap.HashMap[Int, Int] = @hashmap.HashMap::from_array(
    [],
    capacity=128,
  )

  for t = 0; t < opt_cost; t = t + 1 {
    let nt = t + 1
    let next_layer : Array[Int] = []
    for i = 0; i < layer.length(); i = i + 1 {
      let c = layer[i]
      let cx = c % grid.width
      let cy = c / grid.width
      for k = 0; k < 5; k = k + 1 {
        let nx = cx + dx[k]
        let ny = cy + dy[k]
        if !grid.is_free(nx, ny) {
          continue
        }
        let nc = ny * grid.width + nx
        if nt + h_tab[nc] > opt_cost {
          continue
        }
        if is_constrained(constraints, agent, c, nc, nt) {
          continue
        }
        if seen.get_or_default(nc, -1) != nt {
          seen.set(nc, nt)
          next_layer.push(nc)
        }
      }
    }
    if nt == opt_cost && !next_layer.contains(goal) {
      next_layer.push(goal)
    }
    widths[nt] = next_layer.length()
    layer = next_layer
    if layer.is_empty() {
      break
    }
  }
  widths
}
