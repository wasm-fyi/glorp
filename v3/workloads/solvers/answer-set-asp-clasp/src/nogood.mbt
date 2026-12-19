///|
/// CDCL-style 2-Watched-Literal Nogood Propagator, VSIDS Heap, and 1-UIP Conflict Analyzer.

pub struct Nogood {
  lits : Array[Int] // encoded literals: v*2 + sign (0=pos, 1=neg)
  mut w0 : Int
  mut w1 : Int
  learned : Bool
  lbd : Int
}

pub struct VsidsEntry {
  var_id : Int
  activity : Int64
  stamp : Int
}

pub impl Eq for VsidsEntry with equal(self, other) {
  self.var_id == other.var_id && self.stamp == other.stamp
}

pub impl Compare for VsidsEntry with compare(self, other) {
  // Max-heap on activity, tie-break by smaller var_id
  if self.activity != other.activity {
    if self.activity > other.activity {
      1
    } else {
      -1
    }
  } else {
    other.var_id - self.var_id
  }
}

pub fn lit_pos(v : Int) -> Int {
  v * 2
}

pub fn lit_neg(v : Int) -> Int {
  v * 2 + 1
}

pub fn lit_negate(lit : Int) -> Int {
  lit ^ 1
}

pub fn lit_var(lit : Int) -> Int {
  lit >> 1
}

pub fn lit_sign(lit : Int) -> Int {
  lit & 1
}

pub struct SolverState {
  prog : AspProgram
  num_vars : Int
  // 0 = unassigned, 1 = TRUE, -1 = FALSE
  vals : Array[Int]
  phase : Array[Int]
  level : Array[Int]
  reason : Array[Int] // nogood index or -1
  trail : Array[Int] // assigned literals
  trail_lim : Array[Int]
  mut prop_head : Int
  nogoods : Array[Nogood]
  watches : Array[Array[Int]] // lit -> list of nogood indices
  activity : Array[Int64]
  mut act_inc : Int64
  vsids : @priority_queue.PriorityQueue[VsidsEntry]
  mut push_stamp : Int
  seen : Array[Bool]
  mut conflicts : Int
  mut ufs_loops_added : Int
  mut decisions : Int
  mut propagations : Int
  mut init_conflict : Bool
}

pub fn SolverState::new(prog : AspProgram) -> SolverState {
  let num_vars = prog.num_atoms + prog.bodies.length()
  let num_lits = (num_vars + 1) * 2
  let vals = Array::make(num_vars + 1, 0)
  let phase = Array::make(num_vars + 1, 1) // default negative phase for ASP atoms
  let level = Array::make(num_vars + 1, -1)
  let reason = Array::make(num_vars + 1, -1)
  let watches : Array[Array[Int]] = Array::makei(num_lits, fn(_) { [] })
  let activity : Array[Int64] = Array::makei(num_vars + 1, fn(i) {
    (num_vars + 1 - i).to_int64() * 100L
  })
  let vsids : @priority_queue.PriorityQueue[VsidsEntry] = @priority_queue.from_array([])
  let mut stamp = 0
  for v = 1; v <= num_vars; v = v + 1 {
    vsids.push({ var_id: v, activity: activity[v], stamp })
    stamp = stamp + 1
  }

  let st : SolverState = {
    prog,
    num_vars,
    vals,
    phase,
    level,
    reason,
    trail: [],
    trail_lim: [],
    prop_head: 0,
    nogoods: [],
    watches,
    activity,
    act_inc: 1000L,
    vsids,
    push_stamp: stamp,
    seen: Array::make(num_vars + 1, false),
    conflicts: 0,
    ufs_loops_added: 0,
    decisions: 0,
    propagations: 0,
    init_conflict: false,
  }

  // Emit Clark's Completion nogoods
  // 1. Body nogoods
  for b_idx = 0; b_idx < prog.bodies.length(); b_idx = b_idx + 1 {
    let b = prog.bodies[b_idx]
    let bv = b.var_id
    let b_lits : Array[Int] = []
    for i = 0; i < b.pos.length(); i = i + 1 {
      b_lits.push(lit_pos(b.pos[i]))
    }
    for i = 0; i < b.neg.length(); i = i + 1 {
      b_lits.push(lit_neg(b.neg[i]))
    }
    // Forward: { +bv, neg(x) }
    for i = 0; i < b_lits.length(); i = i + 1 {
      if st.add_nogood([lit_pos(bv), lit_negate(b_lits[i])], false) >= 0 {
        st.init_conflict = true
      }
    }
    // Backward: { -bv, x_1, ..., x_m }
    let back : Array[Int] = [lit_neg(bv)]
    for i = 0; i < b_lits.length(); i = i + 1 {
      back.push(b_lits[i])
    }
    if st.add_nogood(back, false) >= 0 {
      st.init_conflict = true
    }
  }

  // 2. Normal rules and integrity constraints
  for i = 0; i < prog.rules.length(); i = i + 1 {
    let r = prog.rules[i]
    let bv = prog.bodies[r.body_id].var_id
    if r.heads.length() == 0 {
      // Integrity constraint :- body => { +bv }
      if st.add_nogood([lit_pos(bv)], false) >= 0 {
        st.init_conflict = true
      }
    } else if !r.is_choice {
      // Normal rule head :- body => { -head, +bv }
      if st.add_nogood([lit_neg(r.heads[0]), lit_pos(bv)], false) >= 0 {
        st.init_conflict = true
      }
    }
  }

  // 3. Support nogoods for each atom a: { +a, -b_1, ..., -b_k }
  for a = 1; a <= prog.num_atoms; a = a + 1 {
    let sup = prog.atom_supports[a]
    let ng : Array[Int] = [lit_pos(a)]
    for j = 0; j < sup.length(); j = j + 1 {
      let bv = prog.bodies[sup[j]].var_id
      ng.push(lit_neg(bv))
    }
    if st.add_nogood(ng, false) >= 0 {
      st.init_conflict = true
    }
  }

  st
}

pub fn SolverState::lit_val(self : SolverState, lit : Int) -> Int {
  let v = self.vals[lit_var(lit)]
  if v == 0 {
    0
  } else if lit_sign(lit) == 0 {
    v
  } else {
    -v
  }
}

pub fn SolverState::cur_level(self : SolverState) -> Int {
  self.trail_lim.length()
}

pub fn SolverState::enqueue(
  self : SolverState,
  lit : Int,
  reason_ng : Int,
) -> Bool {
  let cur = self.lit_val(lit)
  if cur != 0 {
    return cur == 1
  }
  let v = lit_var(lit)
  let s = lit_sign(lit)
  self.vals[v] = if s == 0 { 1 } else { -1 }
  self.phase[v] = s
  self.level[v] = self.cur_level()
  self.reason[v] = reason_ng
  self.trail.push(lit)
  self.propagations = self.propagations + 1
  true
}

///|
/// Add a nogood. Returns -1 if unit-ok/satisfied, or conflict nogood index (>= 0) if immediately falsified.
pub fn SolverState::add_nogood(
  self : SolverState,
  raw_lits : Array[Int],
  learned : Bool,
) -> Int {
  // Deduplicate literals
  let lits : Array[Int] = []
  for i = 0; i < raw_lits.length(); i = i + 1 {
    let l = raw_lits[i]
    if !lits.contains(l) {
      if lits.contains(lit_negate(l)) {
        // Contains l and ~l => trivially satisfied nogood, never fires
        return -1
      }
      lits.push(l)
    }
  }

  let ng_idx = self.nogoods.length()
  if lits.length() == 0 {
    self.nogoods.push({ lits, w0: 0, w1: 0, learned, lbd: 0 })
    return ng_idx
  }
  if lits.length() == 1 {
    self.nogoods.push({ lits, w0: 0, w1: 0, learned, lbd: 1 })
    // Unit nogood { l }: l must be FALSE, so ~l must be TRUE
    let l = lits[0]
    if self.lit_val(l) == 1 {
      return ng_idx
    }
    if !self.enqueue(lit_negate(l), ng_idx) {
      return ng_idx
    }
    return -1
  }

  // Classify literals: non-TRUE (FALSE or UNASSIGNED) vs TRUE
  let non_true : Array[Int] = []
  let mut false_idx = -1
  let mut unass_count = 0
  let mut last_unass = -1
  for i = 0; i < lits.length(); i = i + 1 {
    let v = self.lit_val(lits[i])
    if v != 1 {
      non_true.push(i)
    }
    if v == -1 {
      false_idx = i
    } else if v == 0 {
      unass_count = unass_count + 1
      last_unass = i
    }
  }

  let mut w0 = 0
  let mut w1 = 1
  if learned {
    // lits[0] is asserted literal; put w1 on highest decision level literal
    let mut best_i = 1
    let mut best_lvl = self.level[lit_var(lits[1])]
    for i = 2; i < lits.length(); i = i + 1 {
      let lv = self.level[lit_var(lits[i])]
      if lv > best_lvl {
        best_lvl = lv
        best_i = i
      }
    }
    w1 = best_i
  } else if non_true.length() >= 2 {
    w0 = non_true[0]
    w1 = non_true[1]
  } else if non_true.length() == 1 {
    w0 = non_true[0]
    // Pick highest-level TRUE literal for w1
    let mut best_i = if w0 == 0 { 1 } else { 0 }
    let mut best_lvl = self.level[lit_var(lits[best_i])]
    for i = 0; i < lits.length(); i = i + 1 {
      if i != w0 && self.level[lit_var(lits[i])] > best_lvl {
        best_lvl = self.level[lit_var(lits[i])]
        best_i = i
      }
    }
    w1 = best_i
  } else {
    // All literals are TRUE: pick two highest-level literals for watches
    let mut b0 = 0
    let mut b1 = 1
    if self.level[lit_var(lits[b1])] > self.level[lit_var(lits[b0])] {
      b0 = 1
      b1 = 0
    }
    for i = 2; i < lits.length(); i = i + 1 {
      let lv = self.level[lit_var(lits[i])]
      if lv > self.level[lit_var(lits[b0])] {
        b1 = b0
        b0 = i
      } else if lv > self.level[lit_var(lits[b1])] {
        b1 = i
      }
    }
    w0 = b0
    w1 = b1
  }

  let ng : Nogood = { lits, w0, w1, learned, lbd: lits.length() }
  self.nogoods.push(ng)
  self.watches[lits[w0]].push(ng_idx)
  self.watches[lits[w1]].push(ng_idx)

  if false_idx >= 0 {
    return -1
  }
  if unass_count == 0 {
    return ng_idx
  }
  if unass_count == 1 {
    if !self.enqueue(lit_negate(lits[last_unass]), ng_idx) {
      return ng_idx
    }
  }
  -1
}

///|
/// Two-watched-literal propagation. Returns -1 if consistent, or conflicting nogood index.
pub fn SolverState::propagate(self : SolverState) -> Int {
  while self.prop_head < self.trail.length() {
    let lit = self.trail[self.prop_head]
    self.prop_head = self.prop_head + 1
    // `lit` just became TRUE; inspect nogoods watching `lit`
    let wl = self.watches[lit]
    let mut i = 0
    while i < wl.length() {
      let ng_idx = wl[i]
      let ng = self.nogoods[ng_idx]
      let lits = ng.lits
      let wi = if lits[ng.w0] == lit { 0 } else { 1 }
      let other_w = if wi == 0 { ng.w1 } else { ng.w0 }
      let other_lit = lits[other_w]
      let other_val = self.lit_val(other_lit)
      if other_val == -1 {
        // Other watched literal is FALSE => nogood cannot fire
        i = i + 1
        continue
      }

      // Look for replacement watch that is NOT TRUE (i.e. FALSE or UNASSIGNED)
      let mut found = -1
      for k = 0; k < lits.length(); k = k + 1 {
        if k != ng.w0 && k != ng.w1 && self.lit_val(lits[k]) != 1 {
          found = k
          break
        }
      }
      if found >= 0 {
        if wi == 0 {
          ng.w0 = found
        } else {
          ng.w1 = found
        }
        self.watches[lits[found]].push(ng_idx)
        // Swap-remove from wl
        let last = wl.pop().unwrap()
        if i < wl.length() {
          wl[i] = last
        }
        continue
      }

      // No replacement watch: all other literals are TRUE!
      i = i + 1
      if other_val == 1 {
        // All literals in nogood are TRUE => conflict!
        return ng_idx
      } else {
        // Unit: other_lit is unassigned, must be FALSE => ~other_lit is TRUE
        if !self.enqueue(lit_negate(other_lit), ng_idx) {
          return ng_idx
        }
      }
    }
  }
  -1
}

pub fn SolverState::bump_var(self : SolverState, v : Int) -> Unit {
  self.activity[v] = self.activity[v] + self.act_inc
  if self.activity[v] > 1_000_000_000_000L {
    for k = 1; k <= self.num_vars; k = k + 1 {
      self.activity[k] = self.activity[k] >> 10
    }
    self.act_inc = self.act_inc >> 10
    if self.act_inc < 1L {
      self.act_inc = 1L
    }
  }
  self.vsids.push({ var_id: v, activity: self.activity[v], stamp: self.push_stamp })
  self.push_stamp = self.push_stamp + 1
}

pub fn SolverState::backjump(self : SolverState, target_level : Int) -> Unit {
  while self.trail_lim.length() > target_level {
    let lim = self.trail_lim.pop().unwrap()
    while self.trail.length() > lim {
      let lit = self.trail.pop().unwrap()
      let v = lit_var(lit)
      self.vals[v] = 0
      self.level[v] = -1
      self.reason[v] = -1
      self.vsids.push({ var_id: v, activity: self.activity[v], stamp: self.push_stamp })
      self.push_stamp = self.push_stamp + 1
    }
  }
  self.prop_head = self.trail.length()
}

///|
/// 1-UIP Conflict Analysis on conflicting nogood `confl_idx`.
/// Returns (learned_nogood_lits, backjump_level).
pub fn SolverState::analyze_conflict(
  self : SolverState,
  confl_idx : Int,
) -> (Array[Int], Int) {
  self.conflicts = self.conflicts + 1
  for i = 0; i < self.seen.length(); i = i + 1 {
    self.seen[i] = false
  }

  let cur_lvl = self.cur_level()
  let learned : Array[Int] = [0] // slot 0 reserved for asserting UIP literal
  let mut path_c = 0
  let mut p_lit = -1
  let mut ng_idx = confl_idx
  let mut t_idx = self.trail.length() - 1

  while true {
    let ng = self.nogoods[ng_idx]
    for j = 0; j < ng.lits.length(); j = j + 1 {
      let q = ng.lits[j]
      let qv = lit_var(q)
      if p_lit >= 0 && qv == lit_var(p_lit) {
        continue
      }
      if !self.seen[qv] && self.level[qv] > 0 {
        self.seen[qv] = true
        self.bump_var(qv)
        if self.level[qv] >= cur_lvl {
          path_c = path_c + 1
        } else {
          // Literal q is TRUE on trail, keep q in nogood
          learned.push(q)
        }
      }
    }

    // Find next seen literal on trail
    while t_idx >= 0 && !self.seen[lit_var(self.trail[t_idx])] {
      t_idx = t_idx - 1
    }
    p_lit = self.trail[t_idx]
    let pv = lit_var(p_lit)
    self.seen[pv] = false
    path_c = path_c - 1
    if path_c <= 0 {
      break
    }
    ng_idx = self.reason[pv]
    t_idx = t_idx - 1
  }

  // p_lit is TRUE on trail at cur_lvl; put p_lit at learned[0] so after backjump ~p_lit is asserted!
  learned[0] = p_lit
  let mut bt_lvl = 0
  for i = 1; i < learned.length(); i = i + 1 {
    let lv = self.level[lit_var(learned[i])]
    if lv > bt_lvl {
      bt_lvl = lv
    }
  }
  self.act_inc = self.act_inc + (self.act_inc >> 4) + 10L
  (learned, bt_lvl)
}
