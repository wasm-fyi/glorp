// ============================================================================
// VF2 State-Space Subgraph Isomorphism & Monomorphism Engine
// ============================================================================

priv enum Vf2Mode {
  Induced
  Monomorphism
}

priv struct Vf2Result {
  matches : Array[Array[Int]]
  states_explored : Int
  pruned_checks : Int
}

priv struct Vf2Engine {
  p : LabeledGraph
  t : LabeledGraph
  mode : Vf2Mode
  max_matches : Int
  core_1 : Array[Int]
  core_2 : Array[Int]
  in_1 : Array[Int]
  out_1 : Array[Int]
  in_2 : Array[Int]
  out_2 : Array[Int]
  t1_in_cnt : Array[Int]
  t1_out_cnt : Array[Int]
  t2_in_cnt : Array[Int]
  t2_out_cnt : Array[Int]
  target_by_label : @hashmap.HashMap[Int, Array[Int]]
  matches : Array[Array[Int]]
  mut states_explored : Int
  mut pruned_checks : Int
}

fn Vf2Engine::new(
  p : LabeledGraph,
  t : LabeledGraph,
  mode : Vf2Mode,
  max_matches : Int,
) -> Vf2Engine {
  let target_by_label : @hashmap.HashMap[Int, Array[Int]] = @hashmap.HashMap([], capacity=32)
  for v = 0; v < t.n; v = v + 1 {
    let lbl = t.node_labels[v]
    match target_by_label.get(lbl) {
      Some(arr) => arr.push(v)
      None => target_by_label.set(lbl, [v])
    }
  }
  {
    p,
    t,
    mode,
    max_matches,
    core_1: Array::make(p.n, -1),
    core_2: Array::make(t.n, -1),
    in_1: Array::make(p.n, 0),
    out_1: Array::make(p.n, 0),
    in_2: Array::make(t.n, 0),
    out_2: Array::make(t.n, 0),
    t1_in_cnt: [0],
    t1_out_cnt: [0],
    t2_in_cnt: [0],
    t2_out_cnt: [0],
    target_by_label,
    matches: [],
    states_explored: 0,
    pruned_checks: 0,
  }
}

fn Vf2Engine::is_feasible(self : Vf2Engine, u : Int, v : Int) -> Bool {
  // 1. Semantic node label check
  if self.p.node_labels[u] != self.t.node_labels[v] {
    return false
  }

  // 2. Syntactic R_pred / R_succ + edge label check + look-ahead counts
  let mut p_out_term_in = 0
  let mut p_out_term_out = 0
  let mut p_out_new = 0

  let u_out = self.p.out_adj[u]
  for i = 0; i < u_out.length(); i = i + 1 {
    let e = u_out[i]
    let u2 = e.to
    let c2 = self.core_1[u2]
    if c2 != -1 {
      if self.t.get_edge(v, c2) != e.elabel {
        return false
      }
    } else {
      if self.in_1[u2] > 0 {
        p_out_term_in = p_out_term_in + 1
      }
      if self.out_1[u2] > 0 {
        p_out_term_out = p_out_term_out + 1
      }
      if self.in_1[u2] == 0 && self.out_1[u2] == 0 {
        p_out_new = p_out_new + 1
      }
    }
  }

  let mut p_in_term_in = 0
  let mut p_in_term_out = 0
  let mut p_in_new = 0

  let u_in = self.p.in_adj[u]
  for i = 0; i < u_in.length(); i = i + 1 {
    let e = u_in[i]
    let u2 = e.to
    let c2 = self.core_1[u2]
    if c2 != -1 {
      if self.t.get_edge(c2, v) != e.elabel {
        return false
      }
    } else {
      if self.in_1[u2] > 0 {
        p_in_term_in = p_in_term_in + 1
      }
      if self.out_1[u2] > 0 {
        p_in_term_out = p_in_term_out + 1
      }
      if self.in_1[u2] == 0 && self.out_1[u2] == 0 {
        p_in_new = p_in_new + 1
      }
    }
  }

  let mut t_out_term_in = 0
  let mut t_out_term_out = 0
  let mut t_out_new = 0
  let mut t_out_unmapped = 0

  let v_out = self.t.out_adj[v]
  for i = 0; i < v_out.length(); i = i + 1 {
    let e = v_out[i]
    let v2 = e.to
    let c1 = self.core_2[v2]
    if c1 != -1 {
      match self.mode {
        Induced => {
          if self.p.get_edge(u, c1) != e.elabel {
            return false
          }
        }
        Monomorphism => ()
      }
    } else {
      t_out_unmapped = t_out_unmapped + 1
      if self.in_2[v2] > 0 {
        t_out_term_in = t_out_term_in + 1
      }
      if self.out_2[v2] > 0 {
        t_out_term_out = t_out_term_out + 1
      }
      if self.in_2[v2] == 0 && self.out_2[v2] == 0 {
        t_out_new = t_out_new + 1
      }
    }
  }

  let mut t_in_term_in = 0
  let mut t_in_term_out = 0
  let mut t_in_new = 0
  let mut t_in_unmapped = 0

  let v_in = self.t.in_adj[v]
  for i = 0; i < v_in.length(); i = i + 1 {
    let e = v_in[i]
    let v2 = e.to
    let c1 = self.core_2[v2]
    if c1 != -1 {
      match self.mode {
        Induced => {
          if self.p.get_edge(c1, u) != e.elabel {
            return false
          }
        }
        Monomorphism => ()
      }
    } else {
      t_in_unmapped = t_in_unmapped + 1
      if self.in_2[v2] > 0 {
        t_in_term_in = t_in_term_in + 1
      }
      if self.out_2[v2] > 0 {
        t_in_term_out = t_in_term_out + 1
      }
      if self.in_2[v2] == 0 && self.out_2[v2] == 0 {
        t_in_new = t_in_new + 1
      }
    }
  }

  match self.mode {
    Induced => {
      // Exact VF2 1-step & 2-step look-ahead pruning for induced subgraph isomorphism
      if p_out_term_in > t_out_term_in ||
        p_out_term_out > t_out_term_out ||
        p_in_term_in > t_in_term_in ||
        p_in_term_out > t_in_term_out ||
        p_out_new > t_out_new ||
        p_in_new > t_in_new {
        return false
      }
    }
    Monomorphism => {
      // Safe monomorphism look-ahead: unmapped neighbors of u must fit in unmapped neighbors of v
      let p_out_unmapped = u_out.length() -
        (u_out.length() - (p_out_term_in + p_out_term_out + p_out_new))
      let p_in_unmapped = u_in.length() -
        (u_in.length() - (p_in_term_in + p_in_term_out + p_in_new))
      // Wait: a node can be in BOTH in_1 and out_1, so compute exact unmapped count directly
      let mut p_out_u = 0
      for i = 0; i < u_out.length(); i = i + 1 {
        if self.core_1[u_out[i].to] == -1 {
          p_out_u = p_out_u + 1
        }
      }
      let mut p_in_u = 0
      for i = 0; i < u_in.length(); i = i + 1 {
        if self.core_1[u_in[i].to] == -1 {
          p_in_u = p_in_u + 1
        }
      }
      let _ = p_out_unmapped
      let _ = p_in_unmapped
      if p_out_u > t_out_unmapped || p_in_u > t_in_unmapped {
        return false
      }
    }
  }
  true
}

fn Vf2Engine::choose_pattern_vertex(self : Vf2Engine) -> (Int, Int) {
  // Returns (u, frontier_kind): 0 = T_out, 1 = T_in, 2 = P \ M
  // Pick smallest vertex in T_1^out
  for u = 0; u < self.p.n; u = u + 1 {
    if self.core_1[u] == -1 && self.out_1[u] > 0 {
      return (u, 0)
    }
  }
  for u = 0; u < self.p.n; u = u + 1 {
    if self.core_1[u] == -1 && self.in_1[u] > 0 {
      return (u, 1)
    }
  }
  for u = 0; u < self.p.n; u = u + 1 {
    if self.core_1[u] == -1 {
      return (u, 2)
    }
  }
  (-1, -1)
}

fn Vf2Engine::search_rec(self : Vf2Engine, depth : Int) -> Unit {
  if self.matches.length() >= self.max_matches {
    return
  }
  self.states_explored = self.states_explored + 1
  if depth == self.p.n {
    let sol = Array::makei(self.p.n, fn(i) { self.core_1[i] })
    self.matches.push(sol)
    return
  }

  let (u, kind) = self.choose_pattern_vertex()
  if u < 0 {
    return
  }
  let u_lbl = self.p.node_labels[u]
  let cands : Array[Int] = match self.target_by_label.get(u_lbl) {
    Some(arr) => arr
    None => return
  }

  let next_depth = depth + 1
  for i = 0; i < cands.length(); i = i + 1 {
    if self.matches.length() >= self.max_matches {
      return
    }
    let v = cands[i]
    if self.core_2[v] != -1 {
      continue
    }
    let frontier_ok = match kind {
      0 => self.out_2[v] > 0 || self.t2_out_cnt[0] == 0
      1 => self.in_2[v] > 0 || self.t2_in_cnt[0] == 0
      _ => true
    }
    if !frontier_ok {
      continue
    }
    if !self.is_feasible(u, v) {
      self.pruned_checks = self.pruned_checks + 1
      continue
    }

    // Push (u, v) onto core & update terminal frontier sets with depth markers
    self.core_1[u] = v
    self.core_2[v] = u

    let added_in1 : Array[Int] = []
    let added_out1 : Array[Int] = []
    let added_in2 : Array[Int] = []
    let added_out2 : Array[Int] = []

    let old_in1_u = self.in_1[u]
    let old_out1_u = self.out_1[u]
    if old_in1_u == 0 {
      self.in_1[u] = next_depth
    } else {
      self.t1_in_cnt[0] = self.t1_in_cnt[0] - 1
    }
    if old_out1_u == 0 {
      self.out_1[u] = next_depth
    } else {
      self.t1_out_cnt[0] = self.t1_out_cnt[0] - 1
    }

    let old_in2_v = self.in_2[v]
    let old_out2_v = self.out_2[v]
    if old_in2_v == 0 {
      self.in_2[v] = next_depth
    } else {
      self.t2_in_cnt[0] = self.t2_in_cnt[0] - 1
    }
    if old_out2_v == 0 {
      self.out_2[v] = next_depth
    } else {
      self.t2_out_cnt[0] = self.t2_out_cnt[0] - 1
    }

    for j = 0; j < self.p.in_adj[u].length(); j = j + 1 {
      let w = self.p.in_adj[u][j].to
      if self.in_1[w] == 0 {
        self.in_1[w] = next_depth
        added_in1.push(w)
        if self.core_1[w] == -1 {
          self.t1_in_cnt[0] = self.t1_in_cnt[0] + 1
        }
      }
    }
    for j = 0; j < self.p.out_adj[u].length(); j = j + 1 {
      let w = self.p.out_adj[u][j].to
      if self.out_1[w] == 0 {
        self.out_1[w] = next_depth
        added_out1.push(w)
        if self.core_1[w] == -1 {
          self.t1_out_cnt[0] = self.t1_out_cnt[0] + 1
        }
      }
    }
    for j = 0; j < self.t.in_adj[v].length(); j = j + 1 {
      let w = self.t.in_adj[v][j].to
      if self.in_2[w] == 0 {
        self.in_2[w] = next_depth
        added_in2.push(w)
        if self.core_2[w] == -1 {
          self.t2_in_cnt[0] = self.t2_in_cnt[0] + 1
        }
      }
    }
    for j = 0; j < self.t.out_adj[v].length(); j = j + 1 {
      let w = self.t.out_adj[v][j].to
      if self.out_2[w] == 0 {
        self.out_2[w] = next_depth
        added_out2.push(w)
        if self.core_2[w] == -1 {
          self.t2_out_cnt[0] = self.t2_out_cnt[0] + 1
        }
      }
    }

    self.search_rec(next_depth)

    // Restore frontier state
    for j = 0; j < added_in1.length(); j = j + 1 {
      let w = added_in1[j]
      if self.core_1[w] == -1 {
        self.t1_in_cnt[0] = self.t1_in_cnt[0] - 1
      }
      self.in_1[w] = 0
    }
    for j = 0; j < added_out1.length(); j = j + 1 {
      let w = added_out1[j]
      if self.core_1[w] == -1 {
        self.t1_out_cnt[0] = self.t1_out_cnt[0] - 1
      }
      self.out_1[w] = 0
    }
    for j = 0; j < added_in2.length(); j = j + 1 {
      let w = added_in2[j]
      if self.core_2[w] == -1 {
        self.t2_in_cnt[0] = self.t2_in_cnt[0] - 1
      }
      self.in_2[w] = 0
    }
    for j = 0; j < added_out2.length(); j = j + 1 {
      let w = added_out2[j]
      if self.core_2[w] == -1 {
        self.t2_out_cnt[0] = self.t2_out_cnt[0] - 1
      }
      self.out_2[w] = 0
    }

    if old_in1_u == 0 {
      self.in_1[u] = 0
    } else {
      self.t1_in_cnt[0] = self.t1_in_cnt[0] + 1
    }
    if old_out1_u == 0 {
      self.out_1[u] = 0
    } else {
      self.t1_out_cnt[0] = self.t1_out_cnt[0] + 1
    }
    if old_in2_v == 0 {
      self.in_2[v] = 0
    } else {
      self.t2_in_cnt[0] = self.t2_in_cnt[0] + 1
    }
    if old_out2_v == 0 {
      self.out_2[v] = 0
    } else {
      self.t2_out_cnt[0] = self.t2_out_cnt[0] + 1
    }

    self.core_1[u] = -1
    self.core_2[v] = -1
  }
}

fn run_vf2(
  pattern : LabeledGraph,
  target : LabeledGraph,
  mode : Vf2Mode,
  max_matches : Int,
) -> Vf2Result {
  if pattern.n > target.n {
    return { matches: [], states_explored: 1, pruned_checks: 0 }
  }
  let eng = Vf2Engine::new(pattern, target, mode, max_matches)
  eng.search_rec(0)
  {
    matches: eng.matches,
    states_explored: eng.states_explored,
    pruned_checks: eng.pruned_checks,
  }
}
