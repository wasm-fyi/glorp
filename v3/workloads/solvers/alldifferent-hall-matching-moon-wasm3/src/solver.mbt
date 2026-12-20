fn propagate_all(
  inst : CspInstance,
  doms : Array[Domain],
  mws : MatchingWorkspace,
  rws : ReginWorkspace,
  stats : SolverStats,
) -> Bool {
  let mut progress = true
  while progress {
    progress = false
    // 1. Binary inequality constraints (singleton forward checking)
    for bi = 0; bi < inst.neqs.length(); bi = bi + 1 {
      let c = inst.neqs[bi]
      let du = doms[c.u]
      let dv = doms[c.v]
      if du.size == 0 || dv.size == 0 {
        return false
      }
      if du.size == 1 {
        let vu = du.first_val()
        let forbid_v = vu - c.offset
        if forbid_v >= 0 && forbid_v < inst.n_vals {
          if dv.remove(forbid_v) {
            stats.binary_pruned = stats.binary_pruned + 1
            progress = true
            if dv.size == 0 {
              return false
            }
          }
        }
      }
      if dv.size == 1 {
        let vv = dv.first_val()
        let forbid_u = vv + c.offset
        if forbid_u >= 0 && forbid_u < inst.n_vals {
          if du.remove(forbid_u) {
            stats.binary_pruned = stats.binary_pruned + 1
            progress = true
            if du.size == 0 {
              return false
            }
          }
        }
      }
    }

    // 2. Global AllDifferent GAC via Regin (Hopcroft-Karp + Tarjan SCC)
    for ai = 0; ai < inst.alldiffs.length(); ai = ai + 1 {
      let (ok, changed, _) = regin_propagate(
        mws,
        rws,
        inst.alldiffs[ai],
        doms,
        inst.n_vals,
        stats,
      )
      if !ok {
        return false
      }
      if changed {
        progress = true
      }
    }
  }
  true
}

fn snapshot_doms(doms : Array[Domain]) -> Array[Domain] {
  let n = doms.length()
  let snap : Array[Domain] = Array::makei(n, fn(i) {
    let d = doms[i]
    { lo: d.lo, hi: d.hi, size: d.size }
  })
  snap
}

fn restore_doms(doms : Array[Domain], snap : Array[Domain]) -> Unit {
  for i = 0; i < doms.length(); i = i + 1 {
    doms[i].copy_from(snap[i])
  }
}

fn dfs_solve(
  inst : CspInstance,
  doms : Array[Domain],
  mws : MatchingWorkspace,
  rws : ReginWorkspace,
  stats : SolverStats,
  sol : Array[Int],
  node_limit : Int,
) -> Bool {
  if stats.nodes >= node_limit {
    return false
  }
  stats.nodes = stats.nodes + 1

  if !propagate_all(inst, doms, mws, rws, stats) {
    stats.backtracks = stats.backtracks + 1
    return false
  }

  // MRV variable selection (smallest domain > 1)
  let mut best_var = -1
  let mut best_size = 1000000
  for i = 0; i < inst.n_vars; i = i + 1 {
    let sz = doms[i].size
    if sz == 0 {
      stats.backtracks = stats.backtracks + 1
      return false
    }
    if sz > 1 && sz < best_size {
      best_size = sz
      best_var = i
    }
  }

  if best_var == -1 {
    for i = 0; i < inst.n_vars; i = i + 1 {
      sol[i] = doms[i].first_val()
    }
    return true
  }

  let snap = snapshot_doms(doms)
  let d = snap[best_var]
  for v = 0; v < inst.n_vals; v = v + 1 {
    if d.contains(v) {
      restore_doms(doms, snap)
      doms[best_var] = Domain::singleton(v)
      if dfs_solve(inst, doms, mws, rws, stats, sol, node_limit) {
        return true
      }
      if stats.nodes >= node_limit {
        return false
      }
    }
  }
  restore_doms(doms, snap)
  false
}

pub fn solve_csp(inst : CspInstance) -> (Bool, Array[Int], SolverStats) {
  let doms = Array::makei(inst.n_vars, fn(i) {
    let d = inst.init_doms[i]
    { lo: d.lo, hi: d.hi, size: d.size }
  })
  let mws = MatchingWorkspace::new(inst.n_vars, inst.n_vals)
  let max_nodes = inst.n_vars + inst.n_vals + 4
  let rws = ReginWorkspace::new(max_nodes, max_nodes * inst.n_vals + 64)
  let stats = SolverStats::new()
  let sol = Array::make(inst.n_vars, -1)
  let ok = dfs_solve(inst, doms, mws, rws, stats, sol, 50000)
  (ok, sol, stats)
}

pub fn verify_solution(inst : CspInstance, sol : Array[Int]) -> Bool {
  if sol.length() != inst.n_vars {
    return false
  }
  for i = 0; i < inst.n_vars; i = i + 1 {
    if sol[i] < 0 || sol[i] >= inst.n_vals {
      return false
    }
    if !inst.init_doms[i].contains(sol[i]) {
      return false
    }
  }
  for ai = 0; ai < inst.alldiffs.length(); ai = ai + 1 {
    let group = inst.alldiffs[ai]
    let mut seen_lo = 0UL
    let mut seen_hi = 0UL
    for j = 0; j < group.length(); j = j + 1 {
      let v = sol[group[j]]
      if v < 64 {
        let bit = 1UL << v
        if (seen_lo & bit) != 0UL {
          return false
        }
        seen_lo = seen_lo | bit
      } else {
        let bit = 1UL << (v - 64)
        if (seen_hi & bit) != 0UL {
          return false
        }
        seen_hi = seen_hi | bit
      }
    }
  }
  for bi = 0; bi < inst.neqs.length(); bi = bi + 1 {
    let c = inst.neqs[bi]
    if sol[c.u] - sol[c.v] == c.offset {
      return false
    }
  }
  true
}

/// Hard 9x9 Sudoku (AI Escargot / Arto Inkala style + classic hard puzzles)
pub fn build_sudoku_instance(id : Int, clues : Array[Int]) -> CspInstance {
  let n_vars = 81
  let n_vals = 9
  let init_doms = Array::makei(n_vars, fn(i) {
    let c = clues[i]
    if c > 0 {
      Domain::singleton(c - 1)
    } else {
      Domain::range(9)
    }
  })

  let alldiffs : Array[Array[Int]] = []
  // Rows
  for r = 0; r < 9; r = r + 1 {
    alldiffs.push(Array::makei(9, fn(c) { r * 9 + c }))
  }
  // Cols
  for c = 0; c < 9; c = c + 1 {
    alldiffs.push(Array::makei(9, fn(r) { r * 9 + c }))
  }
  // 3x3 Boxes
  for br = 0; br < 3; br = br + 1 {
    for bc = 0; bc < 3; bc = bc + 1 {
      let box_vars : Array[Int] = []
      for dr = 0; dr < 3; dr = dr + 1 {
        for dc = 0; dc < 3; dc = dc + 1 {
          box_vars.push((br * 3 + dr) * 9 + (bc * 3 + dc))
        }
      }
      alldiffs.push(box_vars)
    }
  }

  { name_id: id, n_vars, n_vals, init_doms, alldiffs, neqs: [] }
}

/// N-Queens encoded as AllDifferent(q[0..n-1]) + diagonal inequalities
pub fn build_nqueens_instance(id : Int, n : Int) -> CspInstance {
  let init_doms = Array::makei(n, fn(_) { Domain::range(n) })
  let alldiffs : Array[Array[Int]] = [Array::makei(n, fn(i) { i })]
  let neqs : Array[BinaryNeq] = []
  for i = 0; i < n; i = i + 1 {
    for j = i + 1; j < n; j = j + 1 {
      let diff = j - i
      neqs.push({ u: i, v: j, offset: diff })
      neqs.push({ u: i, v: j, offset: -diff })
    }
  }
  { name_id: id, n_vars: n, n_vals: n, init_doms, alldiffs, neqs }
}

/// 10x10 Latin Square with Holes (Quasigroup completion)
pub fn build_latin_qwh_instance(id : Int, n : Int, seed_in : UInt64) -> CspInstance {
  // Start from valid Latin square (r + c) % n, then permute rows/cols/symbols & punch holes
  let grid = Array::make(n * n, 0)
  for r = 0; r < n; r = r + 1 {
    for c = 0; c < n; c = c + 1 {
      grid[r * n + c] = (r + c) % n
    }
  }
  // Permute rows, cols, symbols deterministically
  let mut rng = seed_in
  let next_rng = fn() -> UInt64 {
    rng = rng + 0x9e3779b97f4a7c15UL
    let mut z = rng
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
    z ^ (z >> 31)
  }

  let row_perm = Array::makei(n, fn(i) { i })
  let col_perm = Array::makei(n, fn(i) { i })
  let sym_perm = Array::makei(n, fn(i) { i })
  for i = n - 1; i > 0; i = i - 1 {
    let j = (next_rng() % (i + 1).to_uint64()).to_int()
    let tr = row_perm[i]
    row_perm[i] = row_perm[j]
    row_perm[j] = tr

    let jc = (next_rng() % (i + 1).to_uint64()).to_int()
    let tc = col_perm[i]
    col_perm[i] = col_perm[jc]
    col_perm[jc] = tc

    let js = (next_rng() % (i + 1).to_uint64()).to_int()
    let ts = sym_perm[i]
    sym_perm[i] = sym_perm[js]
    sym_perm[js] = ts
  }

  let init_doms = Array::makei(n * n, fn(idx) {
    let r = idx / n
    let c = idx % n
    let val = sym_perm[grid[row_perm[r] * n + col_perm[c]]]
    // Keep ~52% clues (classic QWH phase transition region)
    let keep = (next_rng() % 100UL) < 52UL
    if keep {
      Domain::singleton(val)
    } else {
      Domain::range(n)
    }
  })

  let alldiffs : Array[Array[Int]] = []
  for r = 0; r < n; r = r + 1 {
    alldiffs.push(Array::makei(n, fn(c) { r * n + c }))
  }
  for c = 0; c < n; c = c + 1 {
    alldiffs.push(Array::makei(n, fn(r) { r * n + c }))
  }

  { name_id: id, n_vars: n * n, n_vals: n, init_doms, alldiffs, neqs: [] }
}

/// Overlapping Exam/Resource Timetabling AllDifferent Cliques
pub fn build_clique_timetable(id : Int, n_vars : Int, n_vals : Int, seed_in : UInt64) -> CspInstance {
  let mut rng = seed_in
  let next_rng = fn() -> UInt64 {
    rng = rng + 0x9e3779b97f4a7c15UL
    let mut z = rng
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
    z ^ (z >> 31)
  }

  let init_doms : Array[Domain] = []
  for i = 0; i < n_vars; i = i + 1 {
    let d = Domain::range(n_vals)
    // Remove a few forbidden slots per variable while preserving feasibility
    let base_slot = i % n_vals
    for k = 0; k < 3; k = k + 1 {
      let drop_v = (next_rng() % n_vals.to_uint64()).to_int()
      if drop_v != base_slot && d.size > 4 {
        let _ = d.remove(drop_v)
      }
    }
    init_doms.push(d)
  }

  let alldiffs : Array[Array[Int]] = []
  // Overlapping cliques of size 8..10
  let mut start = 0
  while start + 8 <= n_vars {
    let sz = if start + 10 <= n_vars && (start % 4 == 0) { 10 } else { 8 }
    alldiffs.push(Array::makei(sz, fn(k) { start + k }))
    start = start + 3
  }
  // Strided cliques
  for offset = 0; offset < 3; offset = offset + 1 {
    let grp : Array[Int] = []
    let mut idx = offset
    while idx < n_vars && grp.length() < n_vals {
      grp.push(idx)
      idx = idx + 3
    }
    if grp.length() >= 4 {
      alldiffs.push(grp)
    }
  }

  { name_id: id, n_vars, n_vals, init_doms, alldiffs, neqs: [] }
}
