// ============================================================================
// Core Equality-Saturation E-Graph Engine (Union-Find + Hashcons + Rebuild)
// ============================================================================

priv struct ClassData {
  is_pred : Bool
  mut col_mask : UInt64       // output columns (relation) or referenced columns (predicate)
  mut est_rows : Double       // cardinality (relation) or selectivity in [0,1] (predicate)
  mut sorted_col : Int        // -1 if unknown/unsorted, else guaranteed sorted column ID
  mut is_empty : Bool         // relation known empty OR predicate known FALSE
  mut is_const_true : Bool    // predicate known TRUE
  mut min_tables : Int        // minimum base tables referenced
}

fn ClassData::merge(self : ClassData, other : ClassData) -> Bool {
  let mut changed = false
  if other.is_empty && !self.is_empty {
    self.is_empty = true
    self.est_rows = 0.0
    changed = true
  }
  if other.is_const_true && !self.is_const_true {
    self.is_const_true = true
    if self.is_pred {
      self.est_rows = 1.0
    }
    changed = true
  }
  if other.est_rows < self.est_rows {
    self.est_rows = other.est_rows
    changed = true
  }
  if self.sorted_col == -1 && other.sorted_col != -1 {
    self.sorted_col = other.sorted_col
    changed = true
  }
  if other.min_tables < self.min_tables {
    self.min_tables = other.min_tables
    changed = true
  }
  // Keep tightest output column mask for relations (or union for predicates)
  if !self.is_pred && other.col_mask != 0UL && self.col_mask == 0UL {
    self.col_mask = other.col_mask
    changed = true
  }
  changed
}

priv struct EClass {
  nodes : Array[ENode]
  parents : Array[(ENode, Int)]
  data : ClassData
}

priv struct EGraph {
  catalog : Catalog
  uf_parent : Array[Int]
  uf_rank : Array[Int]
  classes : Array[EClass]
  hashcons : @hashmap.HashMap[ENode, Int]
  worklist : @deque.Deque[Int]
  mut total_nodes : Int
  mut total_unions : Int
  mut rebuild_passes : Int
}

fn EGraph::new(catalog : Catalog) -> EGraph {
  {
    catalog,
    uf_parent: [],
    uf_rank: [],
    classes: [],
    hashcons: @hashmap.HashMap([], capacity=512),
    worklist: @deque.Deque([]),
    total_nodes: 0,
    total_unions: 0,
    rebuild_passes: 0,
  }
}

fn EGraph::find(self : EGraph, id : Int) -> Int {
  let mut cur = id
  while self.uf_parent[cur] != cur {
    let p = self.uf_parent[cur]
    self.uf_parent[cur] = self.uf_parent[p]
    cur = p
  }
  cur
}

fn EGraph::canonicalize(self : EGraph, node : ENode) -> ENode {
  match node {
    NScan(_) | NEmpty(_) | NPredTrue | NPredFalse | NPredEqCol(_, _) | NPredEqLit(_, _) | NPredLtLit(_, _) | NPredGtLit(_, _) => node
    NIndexScan(t, c, p) => NIndexScan(t, c, self.find(p))
    NFilter(p, c) => NFilter(self.find(p), self.find(c))
    NProject(m, c) => NProject(m, self.find(c))
    NInnerJoin(p, l, r) => NInnerJoin(self.find(p), self.find(l), self.find(r))
    NHashJoin(p, l, r) => NHashJoin(self.find(p), self.find(l), self.find(r))
    NMergeJoin(p, l, r) => NMergeJoin(self.find(p), self.find(l), self.find(r))
    NINLJoin(p, o, t, c) => NINLJoin(self.find(p), self.find(o), t, c)
    NSemiJoin(p, l, r) => NSemiJoin(self.find(p), self.find(l), self.find(r))
    NAggregate(gm, ac, op, c) => NAggregate(gm, ac, op, self.find(c))
    NSort(sc, asc, c) => NSort(sc, asc, self.find(c))
    NLimit(n, c) => NLimit(n, self.find(c))
    NUnion(l, r) => NUnion(self.find(l), self.find(r))
    NPredAnd(a, b) => NPredAnd(self.find(a), self.find(b))
    NPredOr(a, b) => NPredOr(self.find(a), self.find(b))
    NPredNot(a) => NPredNot(self.find(a))
  }
}

fn clamp_sel(s : Double) -> Double {
  if s < 0.0001 {
    0.0001
  } else if s > 1.0 {
    1.0
  } else {
    s
  }
}

fn EGraph::make_analysis(self : EGraph, node : ENode) -> ClassData {
  match node {
    NScan(t) => {
      let ts = self.catalog.tables[t]
      {
        is_pred: false,
        col_mask: ts.cols,
        est_rows: ts.rows,
        sorted_col: ts.sorted_col,
        is_empty: false,
        is_const_true: false,
        min_tables: 1,
      }
    }
    NIndexScan(t, idx_col, p) => {
      let ts = self.catalog.tables[t]
      let pd = self.classes[self.find(p)].data
      let sel = if pd.is_empty { 0.0 } else { clamp_sel(pd.est_rows) }
      {
        is_pred: false,
        col_mask: ts.cols,
        est_rows: ts.rows * sel,
        sorted_col: idx_col,
        is_empty: pd.is_empty,
        is_const_true: false,
        min_tables: 1,
      }
    }
    NFilter(p, c) => {
      let pd = self.classes[self.find(p)].data
      let cd = self.classes[self.find(c)].data
      let empty = pd.is_empty || cd.is_empty
      let rows = if empty {
        0.0
      } else if pd.is_const_true {
        cd.est_rows
      } else {
        let r = cd.est_rows * clamp_sel(pd.est_rows)
        if r < 1.0 { 1.0 } else { r }
      }
      {
        is_pred: false,
        col_mask: cd.col_mask,
        est_rows: rows,
        sorted_col: cd.sorted_col,
        is_empty: empty,
        is_const_true: false,
        min_tables: cd.min_tables,
      }
    }
    NProject(m, c) => {
      let cd = self.classes[self.find(c)].data
      let sc = if cd.sorted_col >= 0 && (m & col_bit(cd.sorted_col)) != 0UL {
        cd.sorted_col
      } else {
        -1
      }
      {
        is_pred: false,
        col_mask: m,
        est_rows: cd.est_rows,
        sorted_col: sc,
        is_empty: cd.is_empty,
        is_const_true: false,
        min_tables: cd.min_tables,
      }
    }
    NInnerJoin(p, l, r) | NHashJoin(p, l, r) | NMergeJoin(p, l, r) => {
      let pd = self.classes[self.find(p)].data
      let ld = self.classes[self.find(l)].data
      let rd = self.classes[self.find(r)].data
      let empty = pd.is_empty || ld.is_empty || rd.is_empty
      let rows = if empty {
        0.0
      } else {
        // Estimate equi-join cardinality using predicate selectivity * product
        let est = ld.est_rows * rd.est_rows * pd.est_rows
        let cap = ld.est_rows * rd.est_rows
        let clamped = if est > cap { cap } else if est < 1.0 { 1.0 } else { est }
        clamped
      }
      let sc = match node {
        NMergeJoin(_, _, _) => ld.sorted_col
        _ => -1
      }
      {
        is_pred: false,
        col_mask: ld.col_mask | rd.col_mask,
        est_rows: rows,
        sorted_col: sc,
        is_empty: empty,
        is_const_true: false,
        min_tables: ld.min_tables + rd.min_tables,
      }
    }
    NINLJoin(p, o, inner_tbl, _) => {
      let pd = self.classes[self.find(p)].data
      let od = self.classes[self.find(o)].data
      let ts = self.catalog.tables[inner_tbl]
      let empty = pd.is_empty || od.is_empty
      let rows = if empty {
        0.0
      } else {
        let est = od.est_rows * ts.rows * pd.est_rows
        if est < 1.0 { 1.0 } else { est }
      }
      {
        is_pred: false,
        col_mask: od.col_mask | ts.cols,
        est_rows: rows,
        sorted_col: od.sorted_col,
        is_empty: empty,
        is_const_true: false,
        min_tables: od.min_tables + 1,
      }
    }
    NSemiJoin(p, l, r) => {
      let pd = self.classes[self.find(p)].data
      let ld = self.classes[self.find(l)].data
      let rd = self.classes[self.find(r)].data
      let empty = pd.is_empty || ld.is_empty || rd.is_empty
      let sel = if rd.est_rows <= 0.0 { 0.0 } else { clamp_sel(rd.est_rows * pd.est_rows * 2.0) }
      let rows = if empty { 0.0 } else { let e = ld.est_rows * sel; if e < 1.0 { 1.0 } else { e } }
      {
        is_pred: false,
        col_mask: ld.col_mask,
        est_rows: rows,
        sorted_col: ld.sorted_col,
        is_empty: empty,
        is_const_true: false,
        min_tables: ld.min_tables + rd.min_tables,
      }
    }
    NAggregate(gm, ac, _, c) => {
      let cd = self.classes[self.find(c)].data
      let mut groups = 1.0
      let mut bit = 0
      while bit < 32 {
        if (gm & col_bit(bit)) != 0UL {
          groups = groups * self.catalog.ndv(bit)
        }
        bit = bit + 1
      }
      let rows = if cd.is_empty {
        0.0
      } else if groups > cd.est_rows {
        cd.est_rows
      } else if groups < 1.0 {
        1.0
      } else {
        groups
      }
      {
        is_pred: false,
        col_mask: gm | col_bit(ac),
        est_rows: rows,
        sorted_col: -1,
        is_empty: cd.is_empty,
        is_const_true: false,
        min_tables: cd.min_tables,
      }
    }
    NSort(sc, _, c) => {
      let cd = self.classes[self.find(c)].data
      {
        is_pred: false,
        col_mask: cd.col_mask,
        est_rows: cd.est_rows,
        sorted_col: sc,
        is_empty: cd.is_empty,
        is_const_true: false,
        min_tables: cd.min_tables,
      }
    }
    NLimit(n, c) => {
      let cd = self.classes[self.find(c)].data
      let lim = n.to_double()
      let rows = if cd.est_rows < lim { cd.est_rows } else { lim }
      {
        is_pred: false,
        col_mask: cd.col_mask,
        est_rows: rows,
        sorted_col: cd.sorted_col,
        is_empty: cd.is_empty || n <= 0,
        is_const_true: false,
        min_tables: cd.min_tables,
      }
    }
    NUnion(l, r) => {
      let ld = self.classes[self.find(l)].data
      let rd = self.classes[self.find(r)].data
      {
        is_pred: false,
        col_mask: ld.col_mask | rd.col_mask,
        est_rows: ld.est_rows + rd.est_rows,
        sorted_col: -1,
        is_empty: ld.is_empty && rd.is_empty,
        is_const_true: false,
        min_tables: ld.min_tables + rd.min_tables,
      }
    }
    NEmpty(m) => {
      is_pred: false,
      col_mask: m,
      est_rows: 0.0,
      sorted_col: -1,
      is_empty: true,
      is_const_true: false,
      min_tables: 0,
    }
    // Predicate analyses
    NPredTrue => {
      is_pred: true,
      col_mask: 0UL,
      est_rows: 1.0,
      sorted_col: -1,
      is_empty: false,
      is_const_true: true,
      min_tables: 0,
    }
    NPredFalse => {
      is_pred: true,
      col_mask: 0UL,
      est_rows: 0.0,
      sorted_col: -1,
      is_empty: true,
      is_const_true: false,
      min_tables: 0,
    }
    NPredEqCol(a, b) => {
      let na = self.catalog.ndv(a)
      let nb = self.catalog.ndv(b)
      let denom = if na > nb { na } else { nb }
      let sel = if a == b { 1.0 } else { 1.0 / denom }
      {
        is_pred: true,
        col_mask: col_bit(a) | col_bit(b),
        est_rows: sel,
        sorted_col: -1,
        is_empty: false,
        is_const_true: a == b,
        min_tables: 0,
      }
    }
    NPredEqLit(c, _) => {
      let ndv = self.catalog.ndv(c)
      {
        is_pred: true,
        col_mask: col_bit(c),
        est_rows: clamp_sel(1.0 / ndv),
        sorted_col: -1,
        is_empty: false,
        is_const_true: false,
        min_tables: 0,
      }
    }
    NPredLtLit(c, v) => {
      let sel = clamp_sel(0.05 + (v % 35).to_double() * 0.01)
      {
        is_pred: true,
        col_mask: col_bit(c),
        est_rows: sel,
        sorted_col: -1,
        is_empty: false,
        is_const_true: false,
        min_tables: 0,
      }
    }
    NPredGtLit(c, v) => {
      let sel = clamp_sel(0.05 + (v % 30).to_double() * 0.01)
      {
        is_pred: true,
        col_mask: col_bit(c),
        est_rows: sel,
        sorted_col: -1,
        is_empty: false,
        is_const_true: false,
        min_tables: 0,
      }
    }
    NPredAnd(a, b) => {
      let ad = self.classes[self.find(a)].data
      let bd = self.classes[self.find(b)].data
      let is_f = ad.is_empty || bd.is_empty
      let is_t = ad.is_const_true && bd.is_const_true
      let sel = if is_f { 0.0 } else { ad.est_rows * bd.est_rows }
      {
        is_pred: true,
        col_mask: ad.col_mask | bd.col_mask,
        est_rows: sel,
        sorted_col: -1,
        is_empty: is_f,
        is_const_true: is_t,
        min_tables: 0,
      }
    }
    NPredOr(a, b) => {
      let ad = self.classes[self.find(a)].data
      let bd = self.classes[self.find(b)].data
      let is_t = ad.is_const_true || bd.is_const_true
      let is_f = ad.is_empty && bd.is_empty
      let sel = if is_t {
        1.0
      } else {
        ad.est_rows + bd.est_rows - ad.est_rows * bd.est_rows
      }
      {
        is_pred: true,
        col_mask: ad.col_mask | bd.col_mask,
        est_rows: sel,
        sorted_col: -1,
        is_empty: is_f,
        is_const_true: is_t,
        min_tables: 0,
      }
    }
    NPredNot(a) => {
      let ad = self.classes[self.find(a)].data
      {
        is_pred: true,
        col_mask: ad.col_mask,
        est_rows: if ad.is_empty { 1.0 } else if ad.is_const_true { 0.0 } else { clamp_sel(1.0 - ad.est_rows) },
        sorted_col: -1,
        is_empty: ad.is_const_true,
        is_const_true: ad.is_empty,
        min_tables: 0,
      }
    }
  }
}

fn EGraph::add(self : EGraph, raw_node : ENode) -> Int {
  let node = self.canonicalize(raw_node)
  match self.hashcons.get(node) {
    Some(existing) => self.find(existing)
    None => {
      let id = self.uf_parent.length()
      self.uf_parent.push(id)
      self.uf_rank.push(0)
      let data = self.make_analysis(node)
      let cls : EClass = { nodes: [node], parents: [], data }
      self.classes.push(cls)
      self.hashcons.set(node, id)
      self.total_nodes = self.total_nodes + 1
      let kids = node.children()
      for i = 0; i < kids.length(); i = i + 1 {
        let kc = self.find(kids[i])
        self.classes[kc].parents.push((node, id))
      }
      id
    }
  }
}

fn EGraph::add_expr(self : EGraph, expr : RelExpr) -> Int {
  match expr {
    EScan(t) => self.add(NScan(t))
    EFilter(p, c) => self.add(NFilter(self.add_expr(p), self.add_expr(c)))
    EProject(m, c) => self.add(NProject(m, self.add_expr(c)))
    EInnerJoin(p, l, r) => self.add(NInnerJoin(self.add_expr(p), self.add_expr(l), self.add_expr(r)))
    ESemiJoin(p, l, r) => self.add(NSemiJoin(self.add_expr(p), self.add_expr(l), self.add_expr(r)))
    EAggregate(gm, ac, op, c) => self.add(NAggregate(gm, ac, op, self.add_expr(c)))
    ESort(sc, asc, c) => self.add(NSort(sc, asc, self.add_expr(c)))
    ELimit(n, c) => self.add(NLimit(n, self.add_expr(c)))
    EUnion(l, r) => self.add(NUnion(self.add_expr(l), self.add_expr(r)))
    EPredTrue => self.add(NPredTrue)
    EPredFalse => self.add(NPredFalse)
    EPredEqCol(a, b) => self.add(NPredEqCol(a, b))
    EPredEqLit(c, v) => self.add(NPredEqLit(c, v))
    EPredLtLit(c, v) => self.add(NPredLtLit(c, v))
    EPredGtLit(c, v) => self.add(NPredGtLit(c, v))
    EPredAnd(a, b) => self.add(NPredAnd(self.add_expr(a), self.add_expr(b)))
    EPredOr(a, b) => self.add(NPredOr(self.add_expr(a), self.add_expr(b)))
    EPredNot(a) => self.add(NPredNot(self.add_expr(a)))
  }
}

fn EGraph::union(self : EGraph, id1 : Int, id2 : Int) -> Bool {
  let r1 = self.find(id1)
  let r2 = self.find(id2)
  if r1 == r2 {
    return false
  }
  let (leader, follower) = if self.uf_rank[r1] >= self.uf_rank[r2] {
    if self.uf_rank[r1] == self.uf_rank[r2] {
      self.uf_rank[r1] = self.uf_rank[r1] + 1
    }
    (r1, r2)
  } else {
    (r2, r1)
  }
  self.uf_parent[follower] = leader
  self.total_unions = self.total_unions + 1

  let lc = self.classes[leader]
  let fc = self.classes[follower]
  // Merge nodes and parents from follower into leader
  for i = 0; i < fc.nodes.length(); i = i + 1 {
    lc.nodes.push(fc.nodes[i])
  }
  fc.nodes.clear()
  for i = 0; i < fc.parents.length(); i = i + 1 {
    lc.parents.push(fc.parents[i])
  }
  fc.parents.clear()
  let _ = lc.data.merge(fc.data)

  self.worklist.push_back(leader)
  true
}

fn EGraph::repair(self : EGraph, class_id : Int) -> Unit {
  let root = self.find(class_id)
  let cls = self.classes[root]

  // 1. Canonicalize & deduplicate e-nodes inside this e-class
  let seen_nodes : @hashmap.HashMap[ENode, Bool] = @hashmap.HashMap([], capacity=cls.nodes.length() + 4)
  let dedup_nodes : Array[ENode] = []
  for i = 0; i < cls.nodes.length(); i = i + 1 {
    let old_n = cls.nodes[i]
    let canon_n = self.canonicalize(old_n)
    if !seen_nodes.contains(canon_n) {
      seen_nodes.set(canon_n, true)
      dedup_nodes.push(canon_n)
      self.hashcons.set(canon_n, root)
    }
  }
  cls.nodes.clear()
  for i = 0; i < dedup_nodes.length(); i = i + 1 {
    cls.nodes.push(dedup_nodes[i])
  }

  // 2. Repair parent pointers & restore congruence closure in hashcons
  let old_parents : Array[(ENode, Int)] = []
  for i = 0; i < cls.parents.length(); i = i + 1 {
    old_parents.push(cls.parents[i])
  }
  cls.parents.clear()

  let new_parents : @hashmap.HashMap[ENode, Int] = @hashmap.HashMap([], capacity=old_parents.length() + 4)
  for i = 0; i < old_parents.length(); i = i + 1 {
    let (pnode, pid) = old_parents[i]
    self.hashcons.remove(pnode)
    let cnode = self.canonicalize(pnode)
    let cpid = self.find(pid)
    self.hashcons.set(cnode, cpid)
    match new_parents.get(cnode) {
      Some(other_pid) => {
        let _ = self.union(cpid, other_pid)
      }
      None => ()
    }
    new_parents.set(cnode, self.find(cpid))
  }

  let final_root = self.find(root)
  let target_cls = self.classes[final_root]
  new_parents.each(fn(pn, pid) {
    let fpid = self.find(pid)
    target_cls.parents.push((pn, fpid))
    // Re-evaluate analysis upward if parent class data can tighten
    let updated = self.make_analysis(pn)
    if self.classes[fpid].data.merge(updated) {
      self.worklist.push_back(fpid)
    }
  })
}

fn EGraph::rebuild(self : EGraph) -> Unit {
  while !self.worklist.is_empty() {
    self.rebuild_passes = self.rebuild_passes + 1
    let todo : Array[Int] = []
    let seen : @hashmap.HashMap[Int, Bool] = @hashmap.HashMap([], capacity=64)
    while !self.worklist.is_empty() {
      match self.worklist.pop_front() {
        Some(cid) => {
          let r = self.find(cid)
          if !seen.contains(r) {
            seen.set(r, true)
            todo.push(r)
          }
        }
        None => ()
      }
    }
    for i = 0; i < todo.length(); i = i + 1 {
      self.repair(todo[i])
    }
  }
}

fn EGraph::live_class_count(self : EGraph) -> Int {
  let mut cnt = 0
  for i = 0; i < self.classes.length(); i = i + 1 {
    if self.uf_parent[i] == i {
      cnt = cnt + 1
    }
  }
  cnt
}
