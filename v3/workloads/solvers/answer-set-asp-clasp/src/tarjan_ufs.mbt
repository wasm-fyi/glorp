///|
/// Tarjan Strongly Connected Components (SCC) Detector & Unfounded-Set (UFS) Loop-Nogood Generator.
/// Implements Gebser-Kaufmann-Schaub SCC external-support pruning over the Positive Dependency Graph.

pub struct TarjanState {
  n : Int
  index : Array[Int]
  lowlink : Array[Int]
  on_stack : Array[Bool]
  stack : Array[Int]
  mut cur_index : Int
  sccs : Array[Array[Int]]
}

fn TarjanState::new(n : Int) -> TarjanState {
  {
    n,
    index: Array::make(n + 1, -1),
    lowlink: Array::make(n + 1, 0),
    on_stack: Array::make(n + 1, false),
    stack: [],
    cur_index: 0,
    sccs: [],
  }
}

fn TarjanState::strongconnect(
  self : TarjanState,
  v : Int,
  pdg : Array[Array[Int]],
  active : Array[Bool],
) -> Unit {
  self.index[v] = self.cur_index
  self.lowlink[v] = self.cur_index
  self.cur_index = self.cur_index + 1
  self.stack.push(v)
  self.on_stack[v] = true

  let deps = pdg[v]
  for i = 0; i < deps.length(); i = i + 1 {
    let w = deps[i]
    if !active[w] {
      continue
    }
    if self.index[w] < 0 {
      self.strongconnect(w, pdg, active)
      if self.lowlink[w] < self.lowlink[v] {
        self.lowlink[v] = self.lowlink[w]
      }
    } else if self.on_stack[w] {
      if self.index[w] < self.lowlink[v] {
        self.lowlink[v] = self.index[w]
      }
    }
  }

  if self.lowlink[v] == self.index[v] {
    let comp : Array[Int] = []
    while true {
      let w = self.stack.pop().unwrap()
      self.on_stack[w] = false
      comp.push(w)
      if w == v {
        break
      }
    }
    // Check if nontrivial SCC (|comp| > 1 or self-loop)
    if comp.length() > 1 || deps.contains(v) {
      self.sccs.push(comp)
    }
  }
}

///|
/// Detects an Unfounded Set among non-false atoms and adds loop nogoods to `st`.
/// Returns:
///   -1 if no unfounded set exists (or no new nogood added),
///   >= 0 if a conflict nogood index was immediately triggered,
///   -2 if unit/propagating loop nogoods were added (caller should propagate!).
pub fn detect_and_learn_ufs(st : SolverState) -> Int {
  let n = st.prog.num_atoms
  let active : Array[Bool] = Array::make(n + 1, false)
  for a = 1; a <= n; a = a + 1 {
    if st.vals[a] != -1 {
      active[a] = true
    }
  }

  let tj = TarjanState::new(n)
  for a = 1; a <= n; a = a + 1 {
    if active[a] && tj.index[a] < 0 {
      tj.strongconnect(a, st.prog.pdg_deps, active)
    }
  }

  let mut added_any = false
  for s_i = 0; s_i < tj.sccs.length(); s_i = s_i + 1 {
    let comp = tj.sccs[s_i]
    let in_comp : Array[Bool] = Array::make(n + 1, false)
    for k = 0; k < comp.length(); k = k + 1 {
      in_comp[comp[k]] = true
    }

    // Iteratively mark atoms in `comp` that have an external non-falsified support
    let has_support : Array[Bool] = Array::make(n + 1, false)
    let q : @deque.Deque[Int] = @deque.from_array([])

    for k = 0; k < comp.length(); k = k + 1 {
      let a = comp[k]
      let sups = st.prog.atom_supports[a]
      for b_i = 0; b_i < sups.length(); b_i = b_i + 1 {
        let bid = sups[b_i]
        let bdef = st.prog.bodies[bid]
        if st.vals[bdef.var_id] == -1 {
          continue // Body is already false
        }
        // Check if body depends positively on any atom in `comp`
        let mut depends_in_comp = false
        for p_i = 0; p_i < bdef.pos.length(); p_i = p_i + 1 {
          let p = bdef.pos[p_i]
          if in_comp[p] {
            depends_in_comp = true
            break
          }
        }
        if !depends_in_comp {
          has_support[a] = true
          q.push_back(a)
          break
        }
      }
    }

    // Propagate support within `comp` (if an atom b in comp gets support, other atoms depending on b may too)
    while !q.is_empty() {
      let _supported_atom = q.pop_front().unwrap()
      for k = 0; k < comp.length(); k = k + 1 {
        let a = comp[k]
        if has_support[a] {
          continue
        }
        let sups = st.prog.atom_supports[a]
        for b_i = 0; b_i < sups.length(); b_i = b_i + 1 {
          let bid = sups[b_i]
          let bdef = st.prog.bodies[bid]
          if st.vals[bdef.var_id] == -1 {
            continue
          }
          let mut all_pos_supported = true
          for p_i = 0; p_i < bdef.pos.length(); p_i = p_i + 1 {
            let p = bdef.pos[p_i]
            if in_comp[p] && !has_support[p] {
              all_pos_supported = false
              break
            }
          }
          if all_pos_supported {
            has_support[a] = true
            q.push_back(a)
            break
          }
        }
      }
    }

    // Unmarked atoms in `comp` form an Unfounded Set U!
    let ufs : Array[Int] = []
    let in_ufs : Array[Bool] = Array::make(n + 1, false)
    for k = 0; k < comp.length(); k = k + 1 {
      let a = comp[k]
      if !has_support[a] {
        ufs.push(a)
        in_ufs[a] = true
      }
    }
    if ufs.length() == 0 {
      continue
    }

    // Collect external supporting bodies for U: bodies supporting some a in U with pos(B) /\ U == empty
    let ext_bodies : Array[Int] = []
    for k = 0; k < ufs.length(); k = k + 1 {
      let a = ufs[k]
      let sups = st.prog.atom_supports[a]
      for b_i = 0; b_i < sups.length(); b_i = b_i + 1 {
        let bid = sups[b_i]
        let bdef = st.prog.bodies[bid]
        let mut internal = false
        for p_i = 0; p_i < bdef.pos.length(); p_i = p_i + 1 {
          if in_ufs[bdef.pos[p_i]] {
            internal = true
            break
          }
        }
        if !internal && !ext_bodies.contains(bdef.var_id) {
          ext_bodies.push(bdef.var_id)
        }
      }
    }

    // Emit Loop Nogood { +a, -ext_1, ..., -ext_m } for each a in U
    for k = 0; k < ufs.length(); k = k + 1 {
      let a = ufs[k]
      let loop_ng : Array[Int] = [lit_pos(a)]
      for e_i = 0; e_i < ext_bodies.length(); e_i = e_i + 1 {
        loop_ng.push(lit_neg(ext_bodies[e_i]))
      }
      st.ufs_loops_added = st.ufs_loops_added + 1
      added_any = true
      let rc = st.add_nogood(loop_ng, false)
      if rc >= 0 {
        return rc
      }
    }
  }

  if added_any {
    -2
  } else {
    -1
  }
}
