// ============================================================================
// CSR Edge-Join Physical Executor, Variable-Length Path BFS & Aggregator
// ============================================================================

priv struct BindingRow {
  vars : @hashmap.HashMap[String, Int]
  rel_vars : @hashmap.HashMap[String, Int]
  used_edges : Array[Int]
}

fn BindingRow::clone(self : BindingRow) -> BindingRow {
  let vm : @hashmap.HashMap[String, Int] = @hashmap.from_array([])
  self.vars.each(fn(k, v) { vm.set(k, v) })
  let rm : @hashmap.HashMap[String, Int] = @hashmap.from_array([])
  self.rel_vars.each(fn(k, v) { rm.set(k, v) })
  let ue : Array[Int] = []
  for i = 0; i < self.used_edges.length(); i = i + 1 {
    ue.push(self.used_edges[i])
  }
  { vars: vm, rel_vars: rm, used_edges: ue }
}

fn BindingRow::has_edge(self : BindingRow, eid : Int) -> Bool {
  for i = 0; i < self.used_edges.length(); i = i + 1 {
    if self.used_edges[i] == eid {
      return true
    }
  }
  false
}

fn csr_neighbors(
  g : PropertyGraph,
  vid : Int,
  rel_type : String,
  dir : RelDir,
) -> Array[(Int, Int)] {
  let out : Array[(Int, Int)] = []
  match dir {
    Out | Undir => {
      match g.out_csr.get(rel_type) {
        Some(adj) => {
          let s = adj.offsets[vid]
          let e = adj.offsets[vid + 1]
          for i = s; i < e; i = i + 1 {
            out.push((adj.nbrs[i], adj.eids[i]))
          }
        }
        None => ()
      }
    }
    In => ()
  }
  match dir {
    In | Undir => {
      match g.in_csr.get(rel_type) {
        Some(adj) => {
          let s = adj.offsets[vid]
          let e = adj.offsets[vid + 1]
          for i = s; i < e; i = i + 1 {
            out.push((adj.nbrs[i], adj.eids[i]))
          }
        }
        None => ()
      }
    }
    Out => ()
  }
  out
}

fn expand_varlen_step(
  g : PropertyGraph,
  row : BindingRow,
  start_vid : Int,
  rp : RelPat,
  target : NodePat,
  out_rows : Array[BindingRow],
) -> Unit {
  // BFS/DFS over CSR edges enforcing Cypher relationship uniqueness (no edge visited twice)
  let bound_target : Int? = if target.var_name != "" {
    row.vars.get(target.var_name)
  } else {
    None
  }

  let queue : @deque.Deque[(Int, Int, Array[Int])] = @deque.from_array([(start_vid, 0, [])])
  while queue.length() > 0 {
    match queue.pop_front() {
      None => break
      Some((cur_v, depth, path_edges)) => {
        if depth >= rp.min_hops && depth <= rp.max_hops {
          let v_obj = g.vertices[cur_v]
          let label_ok = v_obj.has_label(target.label)
          let bind_ok = match bound_target {
            Some(bv) => bv == cur_v
            None => true
          }
          if label_ok && bind_ok {
            let nr = row.clone()
            if target.var_name != "" {
              nr.vars.set(target.var_name, cur_v)
            }
            if rp.var_name != "" && path_edges.length() == 1 {
              nr.rel_vars.set(rp.var_name, path_edges[0])
            }
            for i = 0; i < path_edges.length(); i = i + 1 {
              nr.used_edges.push(path_edges[i])
            }
            out_rows.push(nr)
          }
        }
        if depth < rp.max_hops {
          let nbrs = csr_neighbors(g, cur_v, rp.rel_type, rp.dir)
          for i = 0; i < nbrs.length(); i = i + 1 {
            let (nv, eid) = nbrs[i]
            if row.has_edge(eid) {
              continue
            }
            let mut in_path = false
            for j = 0; j < path_edges.length(); j = j + 1 {
              if path_edges[j] == eid {
                in_path = true
                break
              }
            }
            if !in_path {
              let pe2 : Array[Int] = []
              for j = 0; j < path_edges.length(); j = j + 1 {
                pe2.push(path_edges[j])
              }
              pe2.push(eid)
              queue.push_back((nv, depth + 1, pe2))
            }
          }
        }
      }
    }
  }
}

fn eval_expr(g : PropertyGraph, row : BindingRow, expr : Expr) -> PropVal {
  match expr {
    ELit(v) => v
    EId(vname) => {
      match row.vars.get(vname) {
        Some(vid) => PInt(vid.to_int64())
        None => PNull
      }
    }
    EProp(vname, prop) => {
      match row.vars.get(vname) {
        Some(vid) => {
          if prop == "" {
            PInt(g.vertices[vid].id.to_int64())
          } else {
            g.vertices[vid].props.get(prop).unwrap_or(PNull)
          }
        }
        None => {
          match row.rel_vars.get(vname) {
            Some(eid) => g.edges[eid].props.get(prop).unwrap_or(PNull)
            None => PNull
          }
        }
      }
    }
    ENot(inner) => {
      match eval_expr(g, row, inner) {
        PBool(b) => PBool(!b)
        _ => PBool(false)
      }
    }
    EAnd(l, r) => {
      match eval_expr(g, row, l) {
        PBool(true) => {
          match eval_expr(g, row, r) {
            PBool(true) => PBool(true)
            _ => PBool(false)
          }
        }
        _ => PBool(false)
      }
    }
    EOr(l, r) => {
      match eval_expr(g, row, l) {
        PBool(true) => PBool(true)
        _ => {
          match eval_expr(g, row, r) {
            PBool(true) => PBool(true)
            _ => PBool(false)
          }
        }
      }
    }
    ECmp(op, l, r) => {
      let lv = eval_expr(g, row, l)
      let rv = eval_expr(g, row, r)
      match (lv, rv) {
        (PNull, _) | (_, PNull) => PBool(false)
        _ => {
          let ok = match op {
            "=" => prop_eq(lv, rv)
            "<>" => !prop_eq(lv, rv)
            "<" => prop_cmp(lv, rv) < 0
            "<=" => prop_cmp(lv, rv) <= 0
            ">" => prop_cmp(lv, rv) > 0
            ">=" => prop_cmp(lv, rv) >= 0
            _ => false
          }
          PBool(ok)
        }
      }
    }
  }
}

fn eval_where(g : PropertyGraph, row : BindingRow, where_opt : Expr?) -> Bool {
  match where_opt {
    None => true
    Some(e) => {
      match eval_expr(g, row, e) {
        PBool(b) => b
        _ => false
      }
    }
  }
}

priv struct QueryExecResult {
  rows_matched_pre_agg : Int
  output_rows : Array[Array[PropVal]]
  result_hash : UInt64
}

fn has_aggregate(returns : Array[ReturnItem]) -> Bool {
  for i = 0; i < returns.length(); i = i + 1 {
    match returns[i] {
      RCountStar(_) | RCountVar(_, _) | RSumProp(_, _, _) => return true
      RProp(_, _, _) => ()
    }
  }
  false
}

fn execute_cypher(g : PropertyGraph, q : CypherQuery) -> QueryExecResult {
  // Initialize empty binding set
  let mut rows : Array[BindingRow] = [{ vars: @hashmap.from_array([]), rel_vars: @hashmap.from_array([]), used_edges: [] }]

  for p = 0; p < q.patterns.length(); p = p + 1 {
    let pat = q.patterns[p]
    // Bind start node of pattern chain
    let next_rows : Array[BindingRow] = []
    let candidates : Array[Int] = if pat.start.label != "" {
      g.label_index.get(pat.start.label).unwrap_or([])
    } else {
      let all : Array[Int] = []
      for vi = 0; vi < g.vertices.length(); vi = vi + 1 {
        all.push(vi)
      }
      all
    }
    for r = 0; r < rows.length(); r = r + 1 {
      let row = rows[r]
      match (if pat.start.var_name != "" { row.vars.get(pat.start.var_name) } else { None }) {
        Some(bound_v) => {
          if g.vertices[bound_v].has_label(pat.start.label) {
            next_rows.push(row)
          }
        }
        None => {
          for c = 0; c < candidates.length(); c = c + 1 {
            let nr = row.clone()
            if pat.start.var_name != "" {
              nr.vars.set(pat.start.var_name, candidates[c])
            }
            next_rows.push(nr)
          }
        }
      }
    }
    rows = next_rows

    // Expand each CSR hop in chain
    let mut prev_var = pat.start.var_name
    for s = 0; s < pat.steps.length(); s = s + 1 {
      let (rp, target) = pat.steps[s]
      let expanded : Array[BindingRow] = []
      for r = 0; r < rows.length(); r = r + 1 {
        let row = rows[r]
        match row.vars.get(prev_var) {
          Some(sv) => expand_varlen_step(g, row, sv, rp, target, expanded)
          None => ()
        }
      }
      rows = expanded
      prev_var = target.var_name
    }
  }

  // Filter via WHERE
  let filtered : Array[BindingRow] = []
  for r = 0; r < rows.length(); r = r + 1 {
    if eval_where(g, rows[r], q.where_expr) {
      filtered.push(rows[r])
    }
  }

  let matched_pre_agg = filtered.length()
  let is_agg = has_aggregate(q.returns)
  let projected : Array[Array[PropVal]] = []

  if !is_agg {
    for r = 0; r < filtered.length(); r = r + 1 {
      let vals : Array[PropVal] = []
      for k = 0; k < q.returns.length(); k = k + 1 {
        match q.returns[k] {
          RProp(v, prop, _) => vals.push(eval_expr(g, filtered[r], EProp(v, prop)))
          _ => vals.push(PNull)
        }
      }
      projected.push(vals)
    }
  } else {
    // Group by non-aggregate RProp columns
    let groups : @hashmap.HashMap[UInt64, Int] = @hashmap.from_array([])
    let group_keys : Array[Array[PropVal]] = []
    let group_counts : Array[Int64] = []
    let group_sums : Array[Array[Int64]] = []

    for r = 0; r < filtered.length(); r = r + 1 {
      let row = filtered[r]
      let gk : Array[PropVal] = []
      let mut gh = 14695981039346656037UL
      for k = 0; k < q.returns.length(); k = k + 1 {
        match q.returns[k] {
          RProp(v, prop, _) => {
            let pv = eval_expr(g, row, EProp(v, prop))
            gk.push(pv)
            gh = fnv_mix(gh, hash_prop(pv))
          }
          _ => ()
        }
      }
      let gidx = match groups.get(gh) {
        Some(idx) => idx
        None => {
          let idx = group_keys.length()
          groups.set(gh, idx)
          group_keys.push(gk)
          group_counts.push(0L)
          let sums : Array[Int64] = Array::make(q.returns.length(), 0L)
          group_sums.push(sums)
          idx
        }
      }
      group_counts[gidx] = group_counts[gidx] + 1L
      for k = 0; k < q.returns.length(); k = k + 1 {
        match q.returns[k] {
          RSumProp(v, prop, _) => {
            match eval_expr(g, row, EProp(v, prop)) {
              PInt(x) => group_sums[gidx][k] = group_sums[gidx][k] + x
              _ => ()
            }
          }
          _ => ()
        }
      }
    }

    for gidx = 0; gidx < group_keys.length(); gidx = gidx + 1 {
      let vals : Array[PropVal] = []
      let mut gk_pos = 0
      for k = 0; k < q.returns.length(); k = k + 1 {
        match q.returns[k] {
          RProp(_, _, _) => {
            vals.push(group_keys[gidx][gk_pos])
            gk_pos = gk_pos + 1
          }
          RCountStar(_) | RCountVar(_, _) => vals.push(PInt(group_counts[gidx]))
          RSumProp(_, _, _) => vals.push(PInt(group_sums[gidx][k]))
        }
      }
      projected.push(vals)
    }
  }

  // Deterministic canonical sort (ORDER BY column if present, then lexicographical tie-break)
  let order_col : Int = match q.order_by {
    None => 0
    Some(oi) => {
      let mut found = 0
      let target_key = if oi.prop != "" { oi.alias_or_var + "." + oi.prop } else { oi.alias_or_var }
      for k = 0; k < q.returns.length(); k = k + 1 {
        match q.returns[k] {
          RProp(v, pr, _) => if v + "." + pr == target_key { found = k }
          RCountStar(al) | RCountVar(_, al) | RSumProp(_, _, al) => if al == target_key { found = k }
        }
      }
      found
    }
  }
  let desc = match q.order_by {
    Some(oi) => oi.desc
    None => false
  }

  let cmp_rows = fn(a : Array[PropVal], b : Array[PropVal]) -> Int {
    let c0 = prop_cmp(a[order_col], b[order_col])
    if c0 != 0 {
      return if desc { -c0 } else { c0 }
    }
    for k = 0; k < a.length(); k = k + 1 {
      let ck = prop_cmp(a[k], b[k])
      if ck != 0 {
        return ck
      }
    }
    0
  }

  for i = 1; i < projected.length(); i = i + 1 {
    let cur = projected[i]
    let mut j = i - 1
    while j >= 0 && cmp_rows(projected[j], cur) > 0 {
      projected[j + 1] = projected[j]
      j = j - 1
    }
    projected[j + 1] = cur
  }

  let final_rows : Array[Array[PropVal]] = []
  let lim = if q.limit < projected.length() { q.limit } else { projected.length() }
  let mut rh = 14695981039346656037UL
  for i = 0; i < lim; i = i + 1 {
    final_rows.push(projected[i])
    for k = 0; k < projected[i].length(); k = k + 1 {
      rh = fnv_mix(rh, hash_prop(projected[i][k]))
    }
  }

  { rows_matched_pre_agg: matched_pre_agg, output_rows: final_rows, result_hash: rh }
}
