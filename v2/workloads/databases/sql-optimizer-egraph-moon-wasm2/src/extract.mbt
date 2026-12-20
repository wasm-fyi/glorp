// ============================================================================
// Cost Model & Cyclic-Safe Bottom-Up Dijkstra/DP Optimal Plan Extractor
// ============================================================================

priv struct CostConfig {
  hash_mem_rows : Double // spill threshold for HashJoin build side
  seq_page_cost : Double
  idx_probe_cost : Double
  cpu_tuple_cost : Double
}

priv struct ExtractEntry {
  cost : Double
  class_id : Int
} derive(Eq)

// Reverse ordering so moonbitlang/core PriorityQueue (max-heap) pops minimum cost first
impl Compare for ExtractEntry with compare(self, other) -> Int {
  if self.cost < other.cost {
    1
  } else if self.cost > other.cost {
    -1
  } else {
    other.class_id.compare(self.class_id)
  }
}

fn eval_node_cost(
  eg : EGraph,
  cfg : CostConfig,
  node : ENode,
  best_cost : Array[Double],
) -> Double {
  let inf = 1.0e30
  match node {
    NPredTrue | NPredFalse => 0.1
    NPredEqCol(_, _) | NPredEqLit(_, _) | NPredLtLit(_, _) | NPredGtLit(_, _) => 1.0
    NPredAnd(a, b) | NPredOr(a, b) => {
      let ca = best_cost[eg.find(a)]
      let cb = best_cost[eg.find(b)]
      if ca >= inf || cb >= inf { inf } else { ca + cb + 0.5 }
    }
    NPredNot(a) => {
      let ca = best_cost[eg.find(a)]
      if ca >= inf { inf } else { ca + 0.25 }
    }
    NEmpty(_) => 0.5
    NScan(t) => {
      let ts = eg.catalog.tables[t]
      let pages = ts.rows * ts.row_width.to_double() / 8192.0
      pages * cfg.seq_page_cost + ts.rows * cfg.cpu_tuple_cost
    }
    NIndexScan(t, _, p) => {
      let rp = eg.find(p)
      let cp = best_cost[rp]
      if cp >= inf {
        inf
      } else {
        let ts = eg.catalog.tables[t]
        let pd = eg.classes[rp].data
        let sel = if pd.is_empty { 0.0 } else { clamp_sel(pd.est_rows) }
        let matched = ts.rows * sel
        let tree_h = det_log2(ts.rows)
        cp + tree_h * cfg.idx_probe_cost + matched * (cfg.cpu_tuple_cost * 3.0 + cfg.idx_probe_cost * 0.15)
      }
    }
    NFilter(p, c) => {
      let rp = eg.find(p)
      let rc = eg.find(c)
      let cp = best_cost[rp]
      let cc = best_cost[rc]
      if cp >= inf || cc >= inf {
        inf
      } else {
        let in_rows = eg.classes[rc].data.est_rows
        cc + cp + in_rows * cfg.cpu_tuple_cost * 0.8
      }
    }
    NProject(m, c) => {
      let rc = eg.find(c)
      let cc = best_cost[rc]
      if cc >= inf {
        inf
      } else {
        let cd = eg.classes[rc].data
        let kept = popcount_u64(m).to_double()
        let orig = popcount_u64(cd.col_mask).to_double()
        let width_factor = if orig > 0.0 { kept / orig } else { 1.0 }
        cc + cd.est_rows * cfg.cpu_tuple_cost * 0.25 * width_factor
      }
    }
    NInnerJoin(p, l, r) => {
      // Logical-only join gets heavy penalty so physical Hash/Merge/INLJ wins whenever available
      let rp = eg.find(p)
      let rl = eg.find(l)
      let rr = eg.find(r)
      let cp = best_cost[rp]
      let cl = best_cost[rl]
      let cr = best_cost[rr]
      if cp >= inf || cl >= inf || cr >= inf {
        inf
      } else {
        let lr = eg.classes[rl].data.est_rows
        let rr_rows = eg.classes[rr].data.est_rows
        cl + cr + cp + lr * rr_rows * 0.5 + 1.0e11
      }
    }
    NHashJoin(p, l, r) => {
      let rp = eg.find(p)
      let rl = eg.find(l)
      let rr = eg.find(r)
      let cp = best_cost[rp]
      let cl = best_cost[rl]
      let cr = best_cost[rr]
      if cp >= inf || cl >= inf || cr >= inf {
        inf
      } else {
        let build_rows = eg.classes[rl].data.est_rows
        let probe_rows = eg.classes[rr].data.est_rows
        let lcols = popcount_u64(eg.classes[rl].data.col_mask).to_double()
        let width_scale = 0.6 + 0.1 * lcols
        // Grace Hash Join spill penalty if build side exceeds memory budget
        let spill = if build_rows > cfg.hash_mem_rows {
          (build_rows - cfg.hash_mem_rows) * 0.18 + probe_rows * 0.06
        } else {
          0.0
        }
        let build_cost = build_rows * cfg.cpu_tuple_cost * 2.4 * width_scale
        let probe_cost = probe_rows * cfg.cpu_tuple_cost * 1.15
        cl + cr + cp + build_cost + probe_cost + spill
      }
    }
    NMergeJoin(p, l, r) => {
      let rp = eg.find(p)
      let rl = eg.find(l)
      let rr = eg.find(r)
      let cp = best_cost[rp]
      let cl = best_cost[rl]
      let cr = best_cost[rr]
      if cp >= inf || cl >= inf || cr >= inf {
        inf
      } else {
        let lr = eg.classes[rl].data.est_rows
        let rr_rows = eg.classes[rr].data.est_rows
        cl + cr + cp + (lr + rr_rows) * cfg.cpu_tuple_cost * 1.05
      }
    }
    NINLJoin(p, o, inner_tbl, _) => {
      let rp = eg.find(p)
      let ro = eg.find(o)
      let cp = best_cost[rp]
      let co = best_cost[ro]
      if cp >= inf || co >= inf {
        inf
      } else {
        let outer_rows = eg.classes[ro].data.est_rows
        let inner_rows = eg.catalog.tables[inner_tbl].rows
        let tree_h = det_log2(inner_rows)
        co + cp + outer_rows * (tree_h * cfg.idx_probe_cost * 0.65 + cfg.cpu_tuple_cost * 2.0)
      }
    }
    NSemiJoin(p, l, r) => {
      let rp = eg.find(p)
      let rl = eg.find(l)
      let rr = eg.find(r)
      let cp = best_cost[rp]
      let cl = best_cost[rl]
      let cr = best_cost[rr]
      if cp >= inf || cl >= inf || cr >= inf {
        inf
      } else {
        let lr = eg.classes[rl].data.est_rows
        let rr_rows = eg.classes[rr].data.est_rows
        cl + cr + cp + (rr_rows * 2.0 + lr * 0.9) * cfg.cpu_tuple_cost
      }
    }
    NAggregate(_, _, _, c) => {
      let rc = eg.find(c)
      let cc = best_cost[rc]
      if cc >= inf {
        inf
      } else {
        let in_rows = eg.classes[rc].data.est_rows
        cc + in_rows * cfg.cpu_tuple_cost * 1.65
      }
    }
    NSort(_, _, c) => {
      let rc = eg.find(c)
      let cc = best_cost[rc]
      if cc >= inf {
        inf
      } else {
        let in_rows = eg.classes[rc].data.est_rows
        let spill = if in_rows > cfg.hash_mem_rows { in_rows * 0.12 } else { 0.0 }
        cc + in_rows * det_log2(in_rows) * cfg.cpu_tuple_cost * 0.9 + spill
      }
    }
    NLimit(n, c) => {
      let rc = eg.find(c)
      let cc = best_cost[rc]
      if cc >= inf {
        inf
      } else {
        let in_rows = eg.classes[rc].data.est_rows
        let lim = n.to_double()
        // Pipeline early termination reduces cost slightly when limit << input
        let ratio = if in_rows > 1.0 && lim < in_rows {
          0.35 + 0.65 * (lim / in_rows)
        } else {
          1.0
        }
        cc * ratio + lim * cfg.cpu_tuple_cost * 0.2
      }
    }
    NUnion(l, r) => {
      let rl = eg.find(l)
      let rr = eg.find(r)
      let cl = best_cost[rl]
      let cr = best_cost[rr]
      if cl >= inf || cr >= inf {
        inf
      } else {
        cl + cr + 1.0
      }
    }
  }
}

priv struct ExtractResult {
  best_cost : Double
  plan_hash : UInt64
  plan_nodes : Int
  hash_joins : Int
  merge_joins : Int
  inl_joins : Int
  index_scans : Int
  seq_scans : Int
}

// Dijkstra-style monotonic extraction over cyclic e-graph using PriorityQueue
fn extract_best(eg : EGraph, cfg : CostConfig, root_id : Int) -> ExtractResult {
  let n = eg.classes.length()
  let inf = 1.0e30
  let best_cost : Array[Double] = Array::make(n, inf)
  let best_node : Array[ENode?] = Array::make(n, None)
  let pq : @priority_queue.PriorityQueue[ExtractEntry] = @priority_queue.PriorityQueue([])

  // Seed leaf classes (0-arity nodes)
  for i = 0; i < n; i = i + 1 {
    if eg.uf_parent[i] == i {
      let nodes = eg.classes[i].nodes
      for j = 0; j < nodes.length(); j = j + 1 {
        let nd = nodes[j]
        if nd.children().length() == 0 {
          let c = eval_node_cost(eg, cfg, nd, best_cost)
          if c < best_cost[i] {
            best_cost[i] = c
            best_node[i] = Some(nd)
            pq.push({ cost: c, class_id: i })
          }
        }
      }
    }
  }

  // Propagate optimal costs upward to parent e-classes until convergence
  while !pq.is_empty() {
    match pq.pop() {
      None => break
      Some(top) => {
        let cid = eg.find(top.class_id)
        if top.cost > best_cost[cid] + 1.0e-9 {
          continue
        }
        let parents = eg.classes[cid].parents
        for i = 0; i < parents.length(); i = i + 1 {
          let (pnode, raw_pid) = parents[i]
          let pid = eg.find(raw_pid)
          let c = eval_node_cost(eg, cfg, pnode, best_cost)
          if c + 1.0e-9 < best_cost[pid] {
            best_cost[pid] = c
            best_node[pid] = Some(pnode)
            pq.push({ cost: c, class_id: pid })
          }
        }
      }
    }
  }

  // Reconstruct concrete DAG/tree statistics and structural hash from root
  let rroot = eg.find(root_id)
  let mut pnodes = 0
  let mut hjoins = 0
  let mut mjoins = 0
  let mut ijoins = 0
  let mut iscans = 0
  let mut sscans = 0

  fn hash_plan(cid : Int, depth : Int) -> UInt64 {
    if depth > 40 {
      return 0x55AAUL
    }
    let r = eg.find(cid)
    match best_node[r] {
      None => 0xDEADUL
      Some(nd) => {
        pnodes = pnodes + 1
        match nd {
          NHashJoin(_, _, _) => hjoins = hjoins + 1
          NMergeJoin(_, _, _) => mjoins = mjoins + 1
          NINLJoin(_, _, _, _) => ijoins = ijoins + 1
          NIndexScan(_, _, _) => iscans = iscans + 1
          NScan(_) => sscans = sscans + 1
          _ => ()
        }
        let mut h = fnv_u64(14695981039346656037UL, nd.tag_id())
        let kids = nd.children()
        for k = 0; k < kids.length(); k = k + 1 {
          h = fnv_u64(h, hash_plan(kids[k], depth + 1))
        }
        h
      }
    }
  }

  let phash = hash_plan(rroot, 0)
  {
    best_cost: best_cost[rroot],
    plan_hash: phash,
    plan_nodes: pnodes,
    hash_joins: hjoins,
    merge_joins: mjoins,
    inl_joins: ijoins,
    index_scans: iscans,
    seq_scans: sscans,
  }
}
