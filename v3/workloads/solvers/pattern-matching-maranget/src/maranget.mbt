// Maranget Pattern-Match Decision Tree Compiler + Usefulness/Exhaustiveness/Redundancy

priv enum DecisionTree {
  DTFail
  DTLeaf(Int)
  DTSwitch(Occ, Array[(Int, DecisionTree)], DecisionTree?)
}

priv struct MatrixRow {
  pats : Array[Pat]
  action : Int
}

priv struct Matrix {
  rows : Array[MatrixRow]
  cols : Array[Occ]
}

fn eval_tree(dt : DecisionTree, roots : Array[Term]) -> Int {
  match dt {
    DTFail => -1
    DTLeaf(act) => act
    DTSwitch(occ, cases, def_opt) => {
      let t = get_subterm(roots, occ)
      let key = match t {
        TCtor(_, tag, _) => tag
        TInt(v) => v
      }
      for i = 0; i < cases.length(); i = i + 1 {
        let (k, sub) = cases[i]
        if k == key {
          return eval_tree(sub, roots)
        }
      }
      match def_opt {
        Some(d) => eval_tree(d, roots)
        None => -1
      }
    }
  }
}

fn tree_stats(dt : DecisionTree) -> (Int, Int, Int) {
  // Returns (total_nodes, switch_nodes, max_depth)
  match dt {
    DTFail | DTLeaf(_) => (1, 0, 0)
    DTSwitch(_, cases, def_opt) => {
      let mut nodes = 1
      let mut switches = 1
      let mut max_d = 0
      for i = 0; i < cases.length(); i = i + 1 {
        let (_, sub) = cases[i]
        let (sn, ss, sd) = tree_stats(sub)
        nodes = nodes + sn
        switches = switches + ss
        if sd > max_d { max_d = sd }
      }
      match def_opt {
        Some(d) => {
          let (dn, ds, dd) = tree_stats(d)
          nodes = nodes + dn
          switches = switches + ds
          if dd > max_d { max_d = dd }
        }
        None => ()
      }
      (nodes, switches, max_d + 1)
    }
  }
}

fn pat_is_wildcard(p : Pat) -> Bool {
  match p {
    PWild => true
    _ => false
  }
}

// Flatten top-level POr at column `col` into multiple rows preserving order
fn expand_or_at_col(rows : Array[MatrixRow], col : Int) -> Array[MatrixRow] {
  let out : Array[MatrixRow] = []
  fn push_pat(p : Pat, row : MatrixRow) -> Unit {
    match p {
      POr(a, b) => {
        push_pat(a, row)
        push_pat(b, row)
      }
      _ => {
        let ps = row.pats.copy()
        ps[col] = p
        out.push({ pats: ps, action: row.action })
      }
    }
  }
  for r = 0; r < rows.length(); r = r + 1 {
    push_pat(rows[r].pats[col], rows[r])
  }
  out
}

// Collect head constructors appearing in column `col`, returning (is_int_col, type_id, sorted unique keys)
fn collect_heads(rows : Array[MatrixRow], col : Int) -> (Bool, Int, Array[Int]) {
  let seen : @hashmap.HashMap[Int, Bool] = @hashmap.HashMap([])
  let keys : Array[Int] = []
  let mut is_int = false
  let mut type_id = -1
  let expanded = expand_or_at_col(rows, col)
  for i = 0; i < expanded.length(); i = i + 1 {
    match expanded[i].pats[col] {
      PCtor(tid, tag, _) => {
        type_id = tid
        if !seen.contains(tag) {
          seen.set(tag, true)
          keys.push(tag)
        }
      }
      PInt(v) => {
        is_int = true
        if !seen.contains(v) {
          seen.set(v, true)
          keys.push(v)
        }
      }
      _ => ()
    }
  }
  keys.sort()
  (is_int, type_id, keys)
}

// Maranget column selection heuristic:
// 1) Prefer columns that are "needed" (non-wildcard in row 0, or non-wildcard across prefix).
// 2) Among tied columns, maximize number of non-wildcards & minimize signature arity sum (small branching factor).
fn select_column(mat : Matrix, types : Array[TypeSig]) -> Int {
  let ncols = mat.cols.length()
  let nrows = mat.rows.length()
  let mut best_col = 0
  let mut best_score = -1000000000

  for c = 0; c < ncols; c = c + 1 {
    let mut non_wild = 0
    let mut first_row_bonus = 0
    let mut prefix_len = 0
    let mut prefix_broken = false
    for r = 0; r < nrows; r = r + 1 {
      let p = mat.rows[r].pats[c]
      if !pat_is_wildcard(p) {
        non_wild = non_wild + 1
        if r == 0 {
          first_row_bonus = 10000
        }
        if !prefix_broken {
          prefix_len = prefix_len + 1
        }
      } else {
        prefix_broken = true
      }
    }
    if non_wild == 0 {
      continue
    }
    let (is_int, tid, keys) = collect_heads(mat.rows, c)
    let sig_size = if is_int || tid < 0 { 64 } else { types[tid].arities.length() }
    let score = first_row_bonus + prefix_len * 200 + non_wild * 10 - sig_size * 25 - keys.length() * 5
    if score > best_score {
      best_score = score
      best_col = c
    }
  }
  best_col
}

// Specialize matrix on constructor `key` (or int literal `key`) with `arity` sub-columns at `col`
fn specialize_matrix(
  mat : Matrix,
  col : Int,
  is_int : Bool,
  key : Int,
  arity : Int,
) -> Matrix {
  let expanded = expand_or_at_col(mat.rows, col)
  let new_cols : Array[Occ] = []
  let base_occ = mat.cols[col]
  for i = 0; i < col; i = i + 1 {
    new_cols.push(mat.cols[i])
  }
  for k = 0; k < arity; k = k + 1 {
    new_cols.push(occ_child(base_occ, k))
  }
  for i = col + 1; i < mat.cols.length(); i = i + 1 {
    new_cols.push(mat.cols[i])
  }

  let new_rows : Array[MatrixRow] = []
  for r = 0; r < expanded.length(); r = r + 1 {
    let row = expanded[r]
    let p = row.pats[col]
    let matched_subs : Array[Pat]? = match p {
      PWild => Some(Array::make(arity, PWild))
      PInt(v) => if is_int && v == key { Some([]) } else { None }
      PCtor(_, tag, subs) => if !is_int && tag == key { Some(subs) } else { None }
      POr(_, _) => None
    }
    match matched_subs {
      Some(subs) => {
        let np : Array[Pat] = []
        for i = 0; i < col; i = i + 1 {
          np.push(row.pats[i])
        }
        for k = 0; k < subs.length(); k = k + 1 {
          np.push(subs[k])
        }
        for i = col + 1; i < row.pats.length(); i = i + 1 {
          np.push(row.pats[i])
        }
        new_rows.push({ pats: np, action: row.action })
      }
      None => ()
    }
  }

  { rows: new_rows, cols: new_cols }
}

// Default matrix D(P) for rows whose col pattern is wildcard (or Or containing wildcard)
fn default_matrix(mat : Matrix, col : Int) -> Matrix {
  let expanded = expand_or_at_col(mat.rows, col)
  let new_cols : Array[Occ] = []
  for i = 0; i < mat.cols.length(); i = i + 1 {
    if i != col {
      new_cols.push(mat.cols[i])
    }
  }
  let new_rows : Array[MatrixRow] = []
  for r = 0; r < expanded.length(); r = r + 1 {
    let row = expanded[r]
    if pat_is_wildcard(row.pats[col]) {
      let np : Array[Pat] = []
      for i = 0; i < row.pats.length(); i = i + 1 {
        if i != col {
          np.push(row.pats[i])
        }
      }
      new_rows.push({ pats: np, action: row.action })
    }
  }
  { rows: new_rows, cols: new_cols }
}

fn compile_matrix(mat : Matrix, types : Array[TypeSig]) -> DecisionTree {
  if mat.rows.length() == 0 {
    return DTFail
  }
  // If row 0 is all wildcards, it matches unconditionally
  let row0 = mat.rows[0]
  let mut all_wild = true
  for c = 0; c < row0.pats.length(); c = c + 1 {
    if !pat_is_wildcard(row0.pats[c]) {
      all_wild = false
      break
    }
  }
  if all_wild {
    return DTLeaf(row0.action)
  }

  let col = select_column(mat, types)
  let (is_int, tid, keys) = collect_heads(mat.rows, col)
  let occ = mat.cols[col]

  let cases : Array[(Int, DecisionTree)] = []
  for i = 0; i < keys.length(); i = i + 1 {
    let k = keys[i]
    let arity = if is_int { 0 } else { types[tid].arities[k] }
    let smat = specialize_matrix(mat, col, is_int, k, arity)
    cases.push((k, compile_matrix(smat, types)))
  }

  // Need default branch if signature is incomplete (or open int type)
  let is_complete = if is_int || tid < 0 {
    false
  } else {
    keys.length() == types[tid].arities.length()
  }

  let def_opt = if is_complete {
    None
  } else {
    let dmat = default_matrix(mat, col)
    Some(compile_matrix(dmat, types))
  }

  DTSwitch(occ, cases, def_opt)
}

fn compile_patterns(rows : Array[(Array[Pat], Int)], arity : Int, types : Array[TypeSig]) -> DecisionTree {
  let cols = Array::makei(arity, fn(i) { { path: [i] } })
  let mrows = Array::makei(rows.length(), fn(i) {
    let (pats, action) = rows[i]
    { pats, action }
  })
  compile_matrix({ rows: mrows, cols }, types)
}

// Maranget usefulness predicate U(P, q): is vector q useful with respect to matrix P?
fn is_useful(rows : Array[Array[Pat]], q : Array[Pat], types : Array[TypeSig]) -> Bool {
  if rows.length() == 0 {
    return true
  }
  if q.length() == 0 {
    return false
  }

  // Expand q[0] if POr
  match q[0] {
    POr(qa, qb) => {
      let q1 = q.copy()
      q1[0] = qa
      if is_useful(rows, q1, types) {
        return true
      }
      let q2 = q.copy()
      q2[0] = qb
      return is_useful(rows, q2, types)
    }
    _ => ()
  }

  // Expand POr at column 0 of rows
  let exp_rows : Array[Array[Pat]] = []
  fn push_row_pat(p : Pat, r : Array[Pat]) -> Unit {
    match p {
      POr(a, b) => {
        push_row_pat(a, r)
        push_row_pat(b, r)
      }
      _ => {
        let nr = r.copy()
        nr[0] = p
        exp_rows.push(nr)
      }
    }
  }
  for i = 0; i < rows.length(); i = i + 1 {
    push_row_pat(rows[i][0], rows[i])
  }

  match q[0] {
    PCtor(tid, tag, qsubs) => {
      let arity = types[tid].arities[tag]
      let srows : Array[Array[Pat]] = []
      for i = 0; i < exp_rows.length(); i = i + 1 {
        let r = exp_rows[i]
        match r[0] {
          PCtor(_, t2, rsubs) => {
            if t2 == tag {
              let nr : Array[Pat] = []
              for k = 0; k < rsubs.length(); k = k + 1 { nr.push(rsubs[k]) }
              for k = 1; k < r.length(); k = k + 1 { nr.push(r[k]) }
              srows.push(nr)
            }
          }
          PWild => {
            let nr : Array[Pat] = []
            for _k = 0; _k < arity; _k = _k + 1 { nr.push(PWild) }
            for k = 1; k < r.length(); k = k + 1 { nr.push(r[k]) }
            srows.push(nr)
          }
          _ => ()
        }
      }
      let nq : Array[Pat] = []
      for k = 0; k < qsubs.length(); k = k + 1 { nq.push(qsubs[k]) }
      for k = 1; k < q.length(); k = k + 1 { nq.push(q[k]) }
      is_useful(srows, nq, types)
    }
    PInt(v) => {
      let srows : Array[Array[Pat]] = []
      for i = 0; i < exp_rows.length(); i = i + 1 {
        let r = exp_rows[i]
        match r[0] {
          PInt(v2) => {
            if v2 == v {
              let nr : Array[Pat] = []
              for k = 1; k < r.length(); k = k + 1 { nr.push(r[k]) }
              srows.push(nr)
            }
          }
          PWild => {
            let nr : Array[Pat] = []
            for k = 1; k < r.length(); k = k + 1 { nr.push(r[k]) }
            srows.push(nr)
          }
          _ => ()
        }
      }
      let nq : Array[Pat] = []
      for k = 1; k < q.length(); k = k + 1 { nq.push(q[k]) }
      is_useful(srows, nq, types)
    }
    PWild => {
      // Collect head constructors in column 0
      let seen : @hashmap.HashMap[Int, Bool] = @hashmap.HashMap([])
      let keys : Array[Int] = []
      let mut is_int = false
      let mut tid = -1
      for i = 0; i < exp_rows.length(); i = i + 1 {
        match exp_rows[i][0] {
          PCtor(t, tag, _) => {
            tid = t
            if !seen.contains(tag) {
              seen.set(tag, true)
              keys.push(tag)
            }
          }
          PInt(v) => {
            is_int = true
            if !seen.contains(v) {
              seen.set(v, true)
              keys.push(v)
            }
          }
          _ => ()
        }
      }
      let is_complete = if is_int || tid < 0 {
        false
      } else {
        keys.length() == types[tid].arities.length()
      }
      if is_complete {
        for k = 0; k < keys.length(); k = k + 1 {
          let tag = keys[k]
          let arity = types[tid].arities[tag]
          let nq : Array[Pat] = []
          for _j = 0; _j < arity; _j = _j + 1 { nq.push(PWild) }
          for j = 1; j < q.length(); j = j + 1 { nq.push(q[j]) }
          // Specialize exp_rows on tag
          let srows : Array[Array[Pat]] = []
          for i = 0; i < exp_rows.length(); i = i + 1 {
            let r = exp_rows[i]
            match r[0] {
              PCtor(_, t2, rsubs) => {
                if t2 == tag {
                  let nr : Array[Pat] = []
                  for j = 0; j < rsubs.length(); j = j + 1 { nr.push(rsubs[j]) }
                  for j = 1; j < r.length(); j = j + 1 { nr.push(r[j]) }
                  srows.push(nr)
                }
              }
              PWild => {
                let nr : Array[Pat] = []
                for _j = 0; _j < arity; _j = _j + 1 { nr.push(PWild) }
                for j = 1; j < r.length(); j = j + 1 { nr.push(r[j]) }
                srows.push(nr)
              }
              _ => ()
            }
          }
          if is_useful(srows, nq, types) {
            return true
          }
        }
        false
      } else {
        // Default matrix on col 0
        let drows : Array[Array[Pat]] = []
        for i = 0; i < exp_rows.length(); i = i + 1 {
          let r = exp_rows[i]
          if pat_is_wildcard(r[0]) {
            let nr : Array[Pat] = []
            for j = 1; j < r.length(); j = j + 1 { nr.push(r[j]) }
            drows.push(nr)
          }
        }
        let nq : Array[Pat] = []
        for j = 1; j < q.length(); j = j + 1 { nq.push(q[j]) }
        is_useful(drows, nq, types)
      }
    }
    POr(_, _) => false
  }
}

// Synthesize an uncovered witness vector if match is non-exhaustive (Maranget's I(P, n))
fn find_missing_witness(
  rows : Array[Array[Pat]],
  arity : Int,
  types : Array[TypeSig],
) -> Array[Pat]? {
  if rows.length() == 0 {
    return Some(Array::make(arity, PWild))
  }
  if arity == 0 {
    return None
  }

  let exp_rows : Array[Array[Pat]] = []
  fn push_row_pat(p : Pat, r : Array[Pat]) -> Unit {
    match p {
      POr(a, b) => {
        push_row_pat(a, r)
        push_row_pat(b, r)
      }
      _ => {
        let nr = r.copy()
        nr[0] = p
        exp_rows.push(nr)
      }
    }
  }
  for i = 0; i < rows.length(); i = i + 1 {
    push_row_pat(rows[i][0], rows[i])
  }

  let seen : @hashmap.HashMap[Int, Bool] = @hashmap.HashMap([])
  let keys : Array[Int] = []
  let mut is_int = false
  let mut tid = -1
  for i = 0; i < exp_rows.length(); i = i + 1 {
    match exp_rows[i][0] {
      PCtor(t, tag, _) => {
        tid = t
        if !seen.contains(tag) {
          seen.set(tag, true)
          keys.push(tag)
        }
      }
      PInt(v) => {
        is_int = true
        if !seen.contains(v) {
          seen.set(v, true)
          keys.push(v)
        }
      }
      _ => ()
    }
  }
  keys.sort()

  let is_complete = if is_int || tid < 0 {
    false
  } else {
    keys.length() == types[tid].arities.length()
  }

  if is_complete {
    for k = 0; k < keys.length(); k = k + 1 {
      let tag = keys[k]
      let c_arity = types[tid].arities[tag]
      let srows : Array[Array[Pat]] = []
      for i = 0; i < exp_rows.length(); i = i + 1 {
        let r = exp_rows[i]
        match r[0] {
          PCtor(_, t2, rsubs) => {
            if t2 == tag {
              let nr : Array[Pat] = []
              for j = 0; j < rsubs.length(); j = j + 1 { nr.push(rsubs[j]) }
              for j = 1; j < r.length(); j = j + 1 { nr.push(r[j]) }
              srows.push(nr)
            }
          }
          PWild => {
            let nr : Array[Pat] = []
            for _j = 0; _j < c_arity; _j = _j + 1 { nr.push(PWild) }
            for j = 1; j < r.length(); j = j + 1 { nr.push(r[j]) }
            srows.push(nr)
          }
          _ => ()
        }
      }
      match find_missing_witness(srows, c_arity + arity - 1, types) {
        Some(w) => {
          let sub : Array[Pat] = []
          for j = 0; j < c_arity; j = j + 1 { sub.push(w[j]) }
          let out : Array[Pat] = [PCtor(tid, tag, sub)]
          for j = c_arity; j < w.length(); j = j + 1 { out.push(w[j]) }
          return Some(out)
        }
        None => ()
      }
    }
    None
  } else {
    let drows : Array[Array[Pat]] = []
    for i = 0; i < exp_rows.length(); i = i + 1 {
      let r = exp_rows[i]
      if pat_is_wildcard(r[0]) {
        let nr : Array[Pat] = []
        for j = 1; j < r.length(); j = j + 1 { nr.push(r[j]) }
        drows.push(nr)
      }
    }
    match find_missing_witness(drows, arity - 1, types) {
      Some(rest) => {
        let head = if tid >= 0 && !is_int {
          // Pick first missing constructor
          let total_c = types[tid].arities.length()
          let mut missing_tag = 0
          for t = 0; t < total_c; t = t + 1 {
            if !seen.contains(t) {
              missing_tag = t
              break
            }
          }
          let sub = Array::make(types[tid].arities[missing_tag], PWild)
          PCtor(tid, missing_tag, sub)
        } else {
          PWild
        }
        let out : Array[Pat] = [head]
        for j = 0; j < rest.length(); j = j + 1 { out.push(rest[j]) }
        Some(out)
      }
      None => None
    }
  }
}

fn find_useless_clauses(rows : Array[(Array[Pat], Int)], types : Array[TypeSig]) -> Array[Int] {
  let prefix : Array[Array[Pat]] = []
  let useless : Array[Int] = []
  for i = 0; i < rows.length(); i = i + 1 {
    let (pats, _) = rows[i]
    if !is_useful(prefix, pats, types) {
      useless.push(i)
    }
    prefix.push(pats)
  }
  useless
}
