// ============================================================================
// Gutwenger-Mutzel (2001) Corrected Hopcroft-Tarjan PathSearch Split Engine
// ============================================================================

priv struct Triple {
  h : Int
  a : Int
  b : Int
  is_eos : Bool
}

priv struct PathSearchState {
  ctx : PalmContext
  estack : Array[Int]
  tstack : Array[Triple]
  components : Array[SplitComponent]
}

fn PathSearchState::new(ctx : PalmContext) -> PathSearchState {
  let comps : Array[SplitComponent] = []
  for i = 0; i < ctx.pre_bonds.length(); i = i + 1 {
    comps.push(ctx.pre_bonds[i])
  }
  {
    ctx,
    estack: [],
    tstack: [],
    components: comps,
  }
}

fn PathSearchState::tstack_is_eos_or_empty(self : PathSearchState) -> Bool {
  if self.tstack.length() == 0 {
    return true
  }
  self.tstack[self.tstack.length() - 1].is_eos
}

fn PathSearchState::tstack_top(self : PathSearchState) -> Triple {
  self.tstack[self.tstack.length() - 1]
}

fn PathSearchState::tstack_push(self : PathSearchState, h : Int, a : Int, b : Int) -> Unit {
  self.tstack.push({ h, a, b, is_eos: false })
}

fn PathSearchState::tstack_push_eos(self : PathSearchState) -> Unit {
  self.tstack.push({ h: -1, a: -1, b: -1, is_eos: true })
}

fn PathSearchState::tstack_pop(self : PathSearchState) -> Triple {
  self.tstack.pop().unwrap()
}

/// Returns the highest active frond source u entering v, lazily pruning removed fronds.
fn PathSearchState::highpt(self : PathSearchState, v : Int) -> Int {
  let lst = self.ctx.highpt_list[v]
  let mut best = 0
  for i = 0; i < lst.length(); i = i + 1 {
    let wid = lst[i]
    let we = self.ctx.work_edges[wid]
    if !we.removed && we.u > best {
      best = we.u
    }
  }
  best
}

fn PathSearchState::add_frond_to_highpt(self : PathSearchState, wid : Int, target : Int) -> Unit {
  self.ctx.highpt_list[target].push(wid)
}

/// Returns the first non-removed tree child of vertex u (or 0 if none).
fn PathSearchState::first_active_child(self : PathSearchState, u : Int) -> Int {
  let children = self.ctx.tree_children[u]
  for i = 0; i < children.length(); i = i + 1 {
    let c = children[i]
    if self.ctx.parent[c] == u {
      let pe = self.ctx.parent_edge[c]
      if pe >= 0 && !self.ctx.work_edges[pe].removed {
        return c
      }
    }
  }
  0
}

fn PathSearchState::replace_child(self : PathSearchState, par : Int, old_c : Int, new_c : Int) -> Unit {
  let children = self.ctx.tree_children[par]
  for i = 0; i < children.length(); i = i + 1 {
    if children[i] == old_c {
      children[i] = new_c
      return
    }
  }
  children.push(new_c)
}

fn endpoints_match(we : WorkEdge, a : Int, b : Int) -> Bool {
  (we.u == a && we.v == b) || (we.u == b && we.v == a)
}

/// Classifies a finalized split component of >= 3 edges into Bond, Polygon, or Triconnected.
fn classify_component(ctx : PalmContext, edges : Array[Int]) -> RawCompKind {
  let m = edges.length()
  let deg_map : @hashmap.HashMap[Int, Int] = @hashmap.from_array([])
  for i = 0; i < m; i = i + 1 {
    let we = ctx.work_edges[edges[i]]
    deg_map.set(we.u, deg_map.get(we.u).unwrap_or(0) + 1)
    deg_map.set(we.v, deg_map.get(we.v).unwrap_or(0) + 1)
  }
  let v_cnt = deg_map.length()
  if v_cnt == 2 {
    return Bond
  }
  if v_cnt == m {
    let mut all_deg2 = true
    deg_map.each(fn(_, d) {
      if d != 2 {
        all_deg2 = false
      }
    })
    if all_deg2 {
      return Polygon
    }
  }
  Triconnected
}

fn PathSearchState::emit_component(self : PathSearchState, edges : Array[Int]) -> Unit {
  let kind = classify_component(self.ctx, edges)
  self.components.push({ kind, edges })
}

/// Removes an active edge from the working graph (updates deg and active_edge_count).
fn PathSearchState::mark_removed(self : PathSearchState, wid : Int) -> Unit {
  let we = self.ctx.work_edges[wid]
  if !we.removed {
    we.removed = true
    self.ctx.deg[we.u] = self.ctx.deg[we.u] - 1
    self.ctx.deg[we.v] = self.ctx.deg[we.v] - 1
    self.ctx.active_edge_count = self.ctx.active_edge_count - 1
  }
}

/// Inserts a newly created surviving virtual edge into the working graph (updates deg & count).
fn PathSearchState::register_active_virtual(self : PathSearchState, wid : Int, is_tree : Bool) -> Unit {
  let we = self.ctx.work_edges[wid]
  we.is_tree = is_tree
  we.removed = false
  self.ctx.deg[we.u] = self.ctx.deg[we.u] + 1
  self.ctx.deg[we.v] = self.ctx.deg[we.v] + 1
  self.ctx.active_edge_count = self.ctx.active_edge_count + 1
}

/// Merges a newly created surviving virtual edge `ve_rem` with a parallel edge `e_par`
/// into a 3-edge Bond component, returning the fresh surviving virtual edge.
fn PathSearchState::merge_parallel_bond(
  self : PathSearchState,
  u : Int,
  v : Int,
  ve_rem : Int,
  e_par : Int,
  is_tree : Bool,
) -> Int {
  self.mark_removed(ve_rem)
  self.mark_removed(e_par)
  let (b_split, b_rem) = self.ctx.alloc_virtual_pair(u, v)
  self.emit_component([ve_rem, e_par, b_split])
  self.register_active_virtual(b_rem, is_tree)
  b_rem
}

/// Recursive Hopcroft-Tarjan / Gutwenger-Mutzel PathSearch(v).
fn PathSearchState::path_search(self : PathSearchState, v : Int) -> Unit {
  let out = self.ctx.adj_palm[v]
  for ei = 0; ei < out.length(); ei = ei + 1 {
    let e_orig = out[ei]
    let we_orig = self.ctx.work_edges[e_orig]

    if we_orig.is_tree {
      let mut w = we_orig.v
      let was_start = we_orig.start_path

      // Step 1: Update TStack when starting a new path on a tree arc
      if was_start {
        let mut y = 0
        let mut last_b = -1
        let mut popped = false
        while !self.tstack_is_eos_or_empty() && self.tstack_top().a > self.ctx.lowpt1[w] {
          let tr = self.tstack_pop()
          if tr.h > y {
            y = tr.h
          }
          last_b = tr.b
          popped = true
        }
        let sub_hi = w + self.ctx.nd[w] - 1
        if !popped {
          self.tstack_push(sub_hi, self.ctx.lowpt1[w], v)
        } else {
          let hi = if y > sub_hi { y } else { sub_hi }
          self.tstack_push(hi, self.ctx.lowpt1[w], last_b)
        }
        self.tstack_push_eos()
      }

      // Step 2: Recurse on tree child w
      self.path_search(w)

      // Step 3: Push current parent_edge[w] onto EStack (may have been replaced by a Bond virtual edge!)
      let cur_pe = self.ctx.parent_edge[w]
      self.estack.push(cur_pe)

      // Step 4: Check Type-2 separation pairs (while v != 1)
      while v != 1 {
        let has_t = !self.tstack_is_eos_or_empty()
        let top_a_eq_v = has_t && self.tstack_top().a == v
        let fc_w = self.first_active_child(w)
        let is_deg2_tri = self.ctx.deg[w] == 2 && fc_w > w

        if !top_a_eq_v && !is_deg2_tri {
          break
        }

        // Discard trivial Type-2 triple (h, v, w) where parent[b] == v
        if top_a_eq_v && self.ctx.parent[self.tstack_top().b] == v {
          let _ = self.tstack_pop()
          continue
        }

        if is_deg2_tri {
          // Degree-2 triangle split: (v, w) + (w, fc_w) -> virtual (v, fc_w)
          // Only split if at least 2 edges remain outside this 2-edge split
          if self.ctx.active_edge_count <= 3 {
            break
          }
          let e1 = self.estack.pop().unwrap()
          let e2 = self.estack.pop().unwrap()
          self.mark_removed(e1)
          self.mark_removed(e2)

          let (v_split, v_rem0) = self.ctx.alloc_virtual_pair(v, fc_w)
          self.emit_component([e1, e2, v_split])
          self.register_active_virtual(v_rem0, true)

          let mut surv = v_rem0
          // Check if top of EStack is parallel to (v, fc_w)
          while self.estack.length() > 0 && endpoints_match(self.ctx.work_edges[self.estack[self.estack.length() - 1]], v, fc_w) {
            let e_par = self.estack.pop().unwrap()
            surv = self.merge_parallel_bond(v, fc_w, surv, e_par, true)
          }

          self.estack.push(surv)
          self.ctx.parent[fc_w] = v
          self.ctx.parent_edge[fc_w] = surv
          self.replace_child(v, w, fc_w)
          w = fc_w
        } else {
          // Non-trivial Type-2 triple (h, a=v, b)
          let tr = self.tstack_pop()
          let h = tr.h
          let a = tr.a
          let b = tr.b

          let comp_edges : Array[Int] = []
          let mut e_ab = -1

          while self.estack.length() > 0 {
            let top_id = self.estack[self.estack.length() - 1]
            let twe = self.ctx.work_edges[top_id]
            let x_in = twe.u == a || (twe.u >= w && twe.u <= h)
            let y_in = twe.v == a || (twe.v >= w && twe.v <= h)
            if !x_in || !y_in {
              break
            }
            let popped_id = self.estack.pop().unwrap()
            if endpoints_match(twe, a, b) {
              if e_ab == -1 {
                e_ab = popped_id
              } else {
                // Rare second parallel edge; merge immediately with e_ab
                e_ab = self.merge_parallel_bond(a, b, e_ab, popped_id, false)
              }
            } else {
              self.mark_removed(popped_id)
              comp_edges.push(popped_id)
            }
          }

          if comp_edges.length() >= 2 {
            let (v_split, v_rem0) = self.ctx.alloc_virtual_pair(a, b)
            comp_edges.push(v_split)
            self.emit_component(comp_edges)
            self.register_active_virtual(v_rem0, true)

            let mut surv = v_rem0
            if e_ab != -1 {
              surv = self.merge_parallel_bond(a, b, surv, e_ab, true)
            }
            while self.estack.length() > 0 && endpoints_match(self.ctx.work_edges[self.estack[self.estack.length() - 1]], a, b) {
              let e_par = self.estack.pop().unwrap()
              surv = self.merge_parallel_bond(a, b, surv, e_par, true)
            }
            self.estack.push(surv)
            self.ctx.parent[b] = a
            self.ctx.parent_edge[b] = surv
            self.replace_child(a, w, b)
            w = b
          } else {
            // Put back if degenerate (safety guard)
            if e_ab != -1 {
              self.estack.push(e_ab)
            }
            for k = comp_edges.length() - 1; k >= 0; k = k - 1 {
              let cid = comp_edges[k]
              self.register_active_virtual(cid, self.ctx.work_edges[cid].is_tree)
              self.estack.push(cid)
            }
            break
          }
        }
      }

      // Step 5: Check Type-1 separation pair {v, lowpt1[w]}
      let lp1 = self.ctx.lowpt1[w]
      let lp2 = self.ctx.lowpt2[w]
      if lp2 >= v && lp1 < v {
        let sub_lo = w
        let sub_hi = w + self.ctx.nd[w] - 1

        // Count how many edges on top of EStack belong to w's subtree (+ tree arc v->w)
        let mut split_cnt = 0
        let mut idx = self.estack.length() - 1
        while idx >= 0 {
          let we = self.ctx.work_edges[self.estack[idx]]
          let u_in = we.u >= sub_lo && we.u <= sub_hi
          let v_in = we.v >= sub_lo && we.v <= sub_hi
          if u_in || v_in {
            split_cnt = split_cnt + 1
            idx = idx - 1
          } else {
            break
          }
        }

        // Only split if >= 2 edges remain outside this component (leaving >= 3 edges with the virtual edge)
        if split_cnt >= 2 && self.ctx.active_edge_count - split_cnt >= 2 {
          let comp_edges : Array[Int] = []
          for _k = 0; _k < split_cnt; _k = _k + 1 {
            let pid = self.estack.pop().unwrap()
            self.mark_removed(pid)
            comp_edges.push(pid)
          }

          let (v_split, v_rem0) = self.ctx.alloc_virtual_pair(v, lp1)
          comp_edges.push(v_split)
          self.emit_component(comp_edges)
          self.register_active_virtual(v_rem0, false)

          let mut surv = v_rem0
          // Check if top of EStack is parallel to (v, lp1)
          while self.estack.length() > 0 && endpoints_match(self.ctx.work_edges[self.estack[self.estack.length() - 1]], v, lp1) {
            let e_par = self.estack.pop().unwrap()
            surv = self.merge_parallel_bond(v, lp1, surv, e_par, false)
          }

          // Critical Gutwenger-Mutzel case: if lp1 == parent[v], surv is parallel to tree arc (parent[v] -> v)!
          if lp1 == self.ctx.parent[v] {
            let p_edge = self.ctx.parent_edge[v]
            let b_rem = self.merge_parallel_bond(lp1, v, surv, p_edge, true)
            self.ctx.parent_edge[v] = b_rem
          } else {
            self.estack.push(surv)
            self.add_frond_to_highpt(surv, lp1)
          }
        }
      }

      // Step 6: Pop EOS if this tree arc started a path
      if was_start {
        while self.tstack.length() > 0 {
          let tr = self.tstack_pop()
          if tr.is_eos {
            break
          }
        }
      }

      // Step 7: Prune TStack entries invalidated by highpt(v)
      let hp = self.highpt(v)
      while !self.tstack_is_eos_or_empty() {
        let top_t = self.tstack_top()
        if top_t.a != v && top_t.b != v && hp > top_t.h {
          let _ = self.tstack_pop()
        } else {
          break
        }
      }
    } else {
      // Frond e = (v -> w), w < v
      let w = we_orig.v
      if we_orig.start_path {
        let mut y = 0
        let mut last_b = -1
        let mut popped = false
        while !self.tstack_is_eos_or_empty() && self.tstack_top().a > w {
          let tr = self.tstack_pop()
          if tr.h > y {
            y = tr.h
          }
          last_b = tr.b
          popped = true
        }
        if !popped {
          self.tstack_push(v, w, v)
        } else {
          self.tstack_push(y, w, last_b)
        }
      }
      self.estack.push(e_orig)
    }
  }
}

fn compute_split_components(g : MultiGraph) -> (PalmContext, Array[SplitComponent]) {
  let ctx = build_palm_tree(g)
  let state = PathSearchState::new(ctx)
  state.path_search(1)

  // Remaining edges on EStack form the final split component
  if state.estack.length() > 0 {
    let rem : Array[Int] = []
    while state.estack.length() > 0 {
      let pid = state.estack.pop().unwrap()
      state.mark_removed(pid)
      rem.push(pid)
    }
    state.emit_component(rem)
  }

  (ctx, state.components)
}
