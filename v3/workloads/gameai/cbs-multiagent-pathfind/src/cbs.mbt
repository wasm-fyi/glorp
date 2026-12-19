///|
struct CTNode {
  id : Int
  soc : Int
  conflict_count : Int
  constraints : Array[Constraint]
  paths : Array[Array[Int]]
  mdds : Array[Array[Int]]
}

///|
impl Eq for CTNode with equal(self, other) {
  self.soc == other.soc &&
  self.conflict_count == other.conflict_count &&
  self.id == other.id
}

///|
impl Compare for CTNode with compare(self, other) {
  // Min-heap on (soc, conflict_count, id)
  if self.soc != other.soc {
    return other.soc.compare(self.soc)
  }
  if self.conflict_count != other.conflict_count {
    return other.conflict_count.compare(self.conflict_count)
  }
  other.id.compare(self.id)
}

///|
pub struct CbsResult {
  solved : Bool
  soc : Int
  makespan : Int
  ct_expanded : Int
  bypasses : Int
  paths : Array[Array[Int]]
}

///|
fn compute_soc(paths : Array[Array[Int]]) -> Int {
  let mut s = 0
  for i = 0; i < paths.length(); i = i + 1 {
    s = s + (paths[i].length() - 1)
  }
  s
}

///|
fn make_branch_constraint(conf : Conflict, for_b : Bool) -> Constraint {
  if !for_b {
    if conf.is_edge {
      {
        agent: conf.agent_a,
        kind: Edge(conf.cell_a, conf.cell_b, conf.time),
      }
    } else {
      { agent: conf.agent_a, kind: Vertex(conf.cell_a, conf.time) }
    }
  } else if conf.is_edge {
    {
      agent: conf.agent_b,
      kind: Edge(conf.cell_b, conf.cell_a, conf.time),
    }
  } else {
    { agent: conf.agent_b, kind: Vertex(conf.cell_a, conf.time) }
  }
}

///|
pub fn solve_icbs(grid : GridMap, max_ct_nodes : Int) -> CbsResult {
  let n = grid.tasks.length()
  let num_cells = grid.width * grid.height
  let root_paths : Array[Array[Int]] = []
  let root_mdds : Array[Array[Int]] = []
  let empty_constraints : Array[Constraint] = []

  for a = 0; a < n; a = a + 1 {
    let cat = CatTable::build(num_cells, root_paths, -1)
    match spacetime_astar(grid, a, empty_constraints, cat) {
      None =>
        return {
          solved: false,
          soc: 0,
          makespan: 0,
          ct_expanded: 0,
          bypasses: 0,
          paths: [],
        }
      Some(p) => {
        root_paths.push(p)
        root_mdds.push(compute_mdd_widths(grid, a, empty_constraints, p.length() - 1))
      }
    }
  }

  let (c0, _) = analyze_conflicts(root_paths, root_mdds)
  let pq : @priority_queue.PriorityQueue[CTNode] = @priority_queue.from_array([])
  pq.push({
    id: 0,
    soc: compute_soc(root_paths),
    conflict_count: c0,
    constraints: empty_constraints,
    paths: root_paths,
    mdds: root_mdds,
  })

  let mut next_id = 1
  let mut expanded = 0
  let mut bypasses = 0

  while pq.pop() is Some(cur) {
    let (cnt, first_conf) = analyze_conflicts(cur.paths, cur.mdds)
    match first_conf {
      None => {
        let mut ms = 0
        for i = 0; i < cur.paths.length(); i = i + 1 {
          if cur.paths[i].length() - 1 > ms {
            ms = cur.paths[i].length() - 1
          }
        }
        return {
          solved: true,
          soc: cur.soc,
          makespan: ms,
          ct_expanded: expanded,
          bypasses,
          paths: cur.paths,
        }
      }
      Some(conf) => {
        expanded = expanded + 1
        if expanded >= max_ct_nodes {
          break
        }

        // Try ICBS bypassing if conflict is non-cardinal or semi-cardinal
        let mut bypassed = false
        if !(conf.priority is Cardinal) {
          for side = 0; side < 2; side = side + 1 {
            let target_agent = if side == 0 {
              conf.agent_a
            } else {
              conf.agent_b
            }
            let extra = make_branch_constraint(conf, side == 1)
            let trial_c = cur.constraints.copy()
            trial_c.push(extra)
            let cat = CatTable::build(num_cells, cur.paths, target_agent)
            match spacetime_astar(grid, target_agent, trial_c, cat) {
              Some(alt_path) => {
                let old_cost = cur.paths[target_agent].length() - 1
                let new_cost = alt_path.length() - 1
                if new_cost == old_cost {
                  let trial_paths = cur.paths.copy()
                  trial_paths[target_agent] = alt_path
                  let (new_cnt, _) = analyze_conflicts(trial_paths, cur.mdds)
                  if new_cnt < cnt {
                    // Adopt bypass directly without branching CT!
                    cur.paths[target_agent] = alt_path
                    cur.mdds[target_agent] = compute_mdd_widths(
                      grid,
                      target_agent,
                      cur.constraints,
                      new_cost,
                    )
                    pq.push({
                      id: cur.id,
                      soc: cur.soc,
                      conflict_count: new_cnt,
                      constraints: cur.constraints,
                      paths: cur.paths,
                      mdds: cur.mdds,
                    })
                    bypasses = bypasses + 1
                    bypassed = true
                    break
                  }
                }
              }
              None => ()
            }
          }
        }
        if bypassed {
          continue
        }

        // Standard CBS binary branching on both agents
        for side = 0; side < 2; side = side + 1 {
          let target_agent = if side == 0 {
            conf.agent_a
          } else {
            conf.agent_b
          }
          let new_c = cur.constraints.copy()
          new_c.push(make_branch_constraint(conf, side == 1))
          let cat = CatTable::build(num_cells, cur.paths, target_agent)
          match spacetime_astar(grid, target_agent, new_c, cat) {
            Some(new_path) => {
              let child_paths = cur.paths.copy()
              child_paths[target_agent] = new_path
              let child_mdds = cur.mdds.copy()
              child_mdds[target_agent] = compute_mdd_widths(
                grid,
                target_agent,
                new_c,
                new_path.length() - 1,
              )
              let (child_cnt, _) = analyze_conflicts(child_paths, child_mdds)
              pq.push({
                id: next_id,
                soc: compute_soc(child_paths),
                conflict_count: child_cnt,
                constraints: new_c,
                paths: child_paths,
                mdds: child_mdds,
              })
              next_id = next_id + 1
            }
            None => ()
          }
        }
      }
    }
  }

  {
    solved: false,
    soc: 0,
    makespan: 0,
    ct_expanded: expanded,
    bypasses,
    paths: [],
  }
}
