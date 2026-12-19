///|
pub enum ConflictPriority {
  Cardinal     // both agents have MDD width == 1 at time t
  SemiCardinal // one agent has MDD width == 1 at time t
  NonCardinal  // both agents have MDD width > 1 at time t
}

///|
pub fn ConflictPriority::rank(self : ConflictPriority) -> Int {
  match self {
    Cardinal => 3
    SemiCardinal => 2
    NonCardinal => 1
  }
}

///|
pub struct Conflict {
  agent_a : Int
  agent_b : Int
  time : Int
  is_edge : Bool
  cell_a : Int // vertex cell (or edge from_a)
  cell_b : Int // vertex cell (or edge to_a)
  priority : ConflictPriority
}

///|
fn pos_at(path : Array[Int], t : Int) -> Int {
  if t < path.length() {
    path[t]
  } else {
    path[path.length() - 1]
  }
}

///|
fn classify_priority(
  mdds : Array[Array[Int]],
  a : Int,
  b : Int,
  t : Int,
) -> ConflictPriority {
  let wa = if t < mdds[a].length() { mdds[a][t] } else { 1 }
  let wb = if t < mdds[b].length() { mdds[b][t] } else { 1 }
  if wa <= 1 && wb <= 1 {
    Cardinal
  } else if wa <= 1 || wb <= 1 {
    SemiCardinal
  } else {
    NonCardinal
  }
}

///|
/// Detect all vertex and edge-swap conflicts and pick the highest-priority one.
pub fn analyze_conflicts(
  paths : Array[Array[Int]],
  mdds : Array[Array[Int]],
) -> (Int, Conflict?) {
  let n = paths.length()
  let mut max_len = 0
  for i = 0; i < n; i = i + 1 {
    if paths[i].length() > max_len {
      max_len = paths[i].length()
    }
  }

  let mut total_conflicts = 0
  let mut best : Conflict? = None

  for i = 0; i < n; i = i + 1 {
    for j = i + 1; j < n; j = j + 1 {
      for t = 0; t < max_len; t = t + 1 {
        let pi = pos_at(paths[i], t)
        let pj = pos_at(paths[j], t)
        if pi == pj {
          total_conflicts = total_conflicts + 1
          let pri = classify_priority(mdds, i, j, t)
          let cand : Conflict = {
            agent_a: i,
            agent_b: j,
            time: t,
            is_edge: false,
            cell_a: pi,
            cell_b: pj,
            priority: pri,
          }
          match best {
            None => best = Some(cand)
            Some(cur) =>
              if cand.priority.rank() > cur.priority.rank() ||
                (
                  cand.priority.rank() == cur.priority.rank() &&
                  cand.time < cur.time
                ) {
                best = Some(cand)
              }
          }
        }
        if t > 0 {
          let pi_prev = pos_at(paths[i], t - 1)
          let pj_prev = pos_at(paths[j], t - 1)
          if pi_prev == pj && pj_prev == pi && pi != pi_prev {
            total_conflicts = total_conflicts + 1
            let pri = classify_priority(mdds, i, j, t)
            let cand : Conflict = {
              agent_a: i,
              agent_b: j,
              time: t,
              is_edge: true,
              cell_a: pi_prev,
              cell_b: pi,
              priority: pri,
            }
            match best {
              None => best = Some(cand)
              Some(cur) =>
                if cand.priority.rank() > cur.priority.rank() ||
                  (
                    cand.priority.rank() == cur.priority.rank() &&
                    cand.time < cur.time
                  ) {
                  best = Some(cand)
                }
            }
          }
        }
      }
    }
  }
  (total_conflicts, best)
}
