pub enum ConstraintKind {
  Neq(Int, Int)           // x[u] != x[v]
  EqOffset(Int, Int, Int) // x[u] - x[v] == offset
  Adj(Int, Int)           // |x[u] - x[v]| == 1
  ColAdd(Int, Int, Int, Int, Int) // c_in + x[a] + x[b] == x[s] + 10 * c_out (-1 means constant 0)
}

pub struct CspPuzzle {
  id : Int
  n_vars : Int
  init_doms : Array[UInt] // bitmask over values 0..15
  constraints : Array[ConstraintKind]
}

pub struct CbjStats {
  mut nodes : Int
  mut backjumps : Int
  mut levels_skipped : Int
  mut fc_pruned : Int
}

fn highest_bit_u64(mask : UInt64) -> Int {
  if mask == 0UL {
    -1
  } else {
    63 - mask.clz()
  }
}

fn constraint_vars(c : ConstraintKind) -> Array[Int] {
  match c {
    Neq(u, v) => [u, v]
    EqOffset(u, v, _) => [u, v]
    Adj(u, v) => [u, v]
    ColAdd(cin, a, b, s, cout) => {
      let arr : Array[Int] = []
      if cin >= 0 { arr.push(cin) }
      if a >= 0 { arr.push(a) }
      if b >= 0 { arr.push(b) }
      if s >= 0 { arr.push(s) }
      if cout >= 0 { arr.push(cout) }
      arr
    }
  }
}

fn eval_constraint(c : ConstraintKind, vals : Array[Int]) -> Bool {
  match c {
    Neq(u, v) => vals[u] != vals[v]
    EqOffset(u, v, off) => vals[u] - vals[v] == off
    Adj(u, v) => {
      let d = vals[u] - vals[v]
      d == 1 || d == -1
    }
    ColAdd(cin, a, b, s, cout) => {
      let vcin = if cin >= 0 { vals[cin] } else { 0 }
      let va = if a >= 0 { vals[a] } else { 0 }
      let vb = if b >= 0 { vals[b] } else { 0 }
      let vs = if s >= 0 { vals[s] } else { 0 }
      let vcout = if cout >= 0 { vals[cout] } else { 0 }
      vcin + va + vb == vs + 10 * vcout
    }
  }
}

/// Prosser FC-CBJ (Forward Checking with Conflict-Directed Backjumping)
pub fn solve_cbj(puzzle : CspPuzzle) -> (Bool, Array[Int], CbjStats) {
  let n = puzzle.n_vars
  let stats : CbjStats = { nodes: 0, backjumps: 0, levels_skipped: 0, fc_pruned: 0 }
  let vals = Array::make(n, -1)
  let assigned = Array::make(n, false)

  // Per-level domain snapshots and remaining-value masks
  let cur_doms = Array::makei(n, fn(i) { puzzle.init_doms[i] })
  let saved_doms : Array[Array[UInt]] = Array::makei(n, fn(_) { Array::make(n, 0U) })
  let saved_confs : Array[Array[UInt64]] = Array::makei(n, fn(_) { Array::make(n, 0UL) })
  let conf_set : Array[UInt64] = Array::make(n, 0UL)

  // Build adjacency: constraints per variable
  let var_cons : Array[Array[Int]] = Array::makei(n, fn(_) { [] })
  let con_vars : Array[Array[Int]] = Array::makei(puzzle.constraints.length(), fn(ci) {
    let vs = constraint_vars(puzzle.constraints[ci])
    // Deduplicate variable indices in constraint
    let uniq : Array[Int] = []
    for k = 0; k < vs.length(); k = k + 1 {
      let v = vs[k]
      let mut seen = false
      for j = 0; j < uniq.length(); j = j + 1 {
        if uniq[j] == v {
          seen = true
          break
        }
      }
      if !seen {
        uniq.push(v)
        var_cons[v].push(ci)
      }
    }
    uniq
  })

  let mut level = 0
  // Backup initial state for level 0
  for k = 0; k < n; k = k + 1 {
    saved_doms[0][k] = cur_doms[k]
    saved_confs[0][k] = conf_set[k]
  }

  while level >= 0 && level < n {
    let mut picked = false
    while cur_doms[level] != 0U && !picked {
      let v = cur_doms[level].ctz()
      cur_doms[level] = cur_doms[level] & (cur_doms[level] - 1U)

      // Save snapshot before trying level = v
      for k = level + 1; k < n; k = k + 1 {
        saved_doms[level][k] = cur_doms[k]
        saved_confs[level][k] = conf_set[k]
      }

      vals[level] = v
      assigned[level] = true
      stats.nodes = stats.nodes + 1

      let mut consistent = true
      let mut fail_conf = 0UL

      // Check constraints incident to `level`
      let clist = var_cons[level]
      for idx = 0; idx < clist.length() && consistent; idx = idx + 1 {
        let ci = clist[idx]
        let vs = con_vars[ci]
        let mut unass_count = 0
        let mut unass_var = -1
        let mut cmask = 0UL
        for k = 0; k < vs.length(); k = k + 1 {
          let w = vs[k]
          if assigned[w] {
            if w != level {
              cmask = cmask | (1UL << w)
            }
          } else {
            unass_count = unass_count + 1
            unass_var = w
          }
        }

        let con = puzzle.constraints[ci]
        if unass_count == 0 {
          if !eval_constraint(con, vals) {
            consistent = false
            fail_conf = cmask
          }
        } else if unass_count == 1 && unass_var > level {
          // Forward-check `unass_var`
          let mut d = cur_doms[unass_var]
          let mut new_d = 0U
          let mut pruned_any = false
          while d != 0U {
            let cand = d.ctz()
            d = d & (d - 1U)
            vals[unass_var] = cand
            if eval_constraint(con, vals) {
              new_d = new_d | (1U << cand)
            } else {
              pruned_any = true
              stats.fc_pruned = stats.fc_pruned + 1
            }
          }
          vals[unass_var] = -1
          if pruned_any {
            cur_doms[unass_var] = new_d
            conf_set[unass_var] = conf_set[unass_var] | cmask | (1UL << level)
          }
          if new_d == 0U {
            consistent = false
            fail_conf = conf_set[unass_var] & ((1UL << level) - 1UL)
          }
        }
      }

      if consistent {
        picked = true
      } else {
        // Restore future domains/confs and record conflict at `level`
        assigned[level] = false
        vals[level] = -1
        conf_set[level] = conf_set[level] | fail_conf
        for k = level + 1; k < n; k = k + 1 {
          cur_doms[k] = saved_doms[level][k]
          conf_set[k] = saved_confs[level][k]
        }
      }
    }

    if picked {
      level = level + 1
    } else {
      // Conflict-directed backjump!
      assigned[level] = false
      vals[level] = -1
      let h = highest_bit_u64(conf_set[level])
      if h < 0 {
        return (false, vals, stats)
      }
      stats.backjumps = stats.backjumps + 1
      if level - h > 1 {
        stats.levels_skipped = stats.levels_skipped + (level - h - 1)
      }
      conf_set[h] = conf_set[h] | (conf_set[level] & ((1UL << h) - 1UL))
      // Clear assignments and restore domains from h+1..level
      for k = h + 1; k < n; k = k + 1 {
        assigned[k] = false
        vals[k] = -1
        cur_doms[k] = saved_doms[h][k]
        conf_set[k] = saved_confs[h][k]
      }
      assigned[h] = false
      vals[h] = -1
      level = h
    }
  }

  (level == n, vals, stats)
}

pub fn verify_puzzle(puzzle : CspPuzzle, vals : Array[Int]) -> Bool {
  if vals.length() != puzzle.n_vars {
    return false
  }
  for i = 0; i < puzzle.n_vars; i = i + 1 {
    let v = vals[i]
    if v < 0 || v >= 16 || ((puzzle.init_doms[i] >> v) & 1U) == 0U {
      return false
    }
  }
  for ci = 0; ci < puzzle.constraints.length(); ci = ci + 1 {
    if !eval_constraint(puzzle.constraints[ci], vals) {
      return false
    }
  }
  true
}
