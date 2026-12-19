// ============================================================================
// Relational Algebra, Predicate & Physical Rewrite Rules + Equality Saturation
// ============================================================================

priv enum RewriteAction {
  UnionExisting(Int, Int)             // target_class, existing_class
  UnionNode(Int, ENode)               // target_class, new single node
  // Custom structured rewrite actions for complex multi-node patterns
  JoinAssocLR(Int, Int, Int, Int, Int, Int) // cls, p1, p2, a, b, c -> Join(p2, a, Join(p1, b, c))
  JoinAssocRL(Int, Int, Int, Int, Int, Int) // cls, p1, p2, a, b, c -> Join(p2, Join(p1, a, b), c)
  FilterPushLeft(Int, Int, Int, Int, Int)   // cls, fp, jp, l, r -> Join(jp, Filter(fp, l), r)
  FilterPushRight(Int, Int, Int, Int, Int)  // cls, fp, jp, l, r -> Join(jp, l, Filter(fp, r))
  FilterAbsorbJoin(Int, Int, Int, Int, Int) // cls, fp, jp, l, r -> Join(And(jp, fp), l, r)
  FilterSplit(Int, Int, Int, Int)           // cls, p1, p2, child -> Filter(p1, Filter(p2, child))
  FilterFuse(Int, Int, Int, Int)            // cls, p1, p2, child -> Filter(And(p1, p2), child)
  FilterSwap(Int, Int, Int, Int)            // cls, p1, p2, child -> Filter(p2, Filter(p1, child))
  FilterPushProj(Int, Int, UInt64, Int)     // cls, fp, mask, child -> Project(mask, Filter(fp, child))
  FilterPushAgg(Int, Int, UInt64, Int, Int, Int) // cls, fp, gm, ac, op, child
  FilterPushUnion(Int, Int, Int, Int)       // cls, fp, l, r -> Union(Filter(fp, l), Filter(fp, r))
  ProjectPushJoin(Int, UInt64, Int, Int, Int, UInt64, UInt64) // cls, m, jp, l, r, ml, mr
  LimitPushUnion(Int, Int, Int, Int)        // cls, n, l, r -> Limit(n, Union(Limit(n, l), Limit(n, r)))
  SemiPushJoin(Int, Int, Int, Int, Int, Int) // cls, sp, jp, l, r, s -> Join(jp, Semi(sp, l, s), r)
  MakeMergeJoinSorted(Int, Int, Int, Int, Int, Int) // cls, jp, c1, c2, l, r
  PredAssocLR(Int, Int, Int, Int)           // cls, a, b, c -> And(a, And(b, c))
  PredAssocRL(Int, Int, Int, Int)           // cls, a, b, c -> And(And(a, b), c)
}

fn find_eq_cols(eg : EGraph, pred_cid : Int) -> Array[(Int, Int)] {
  let out : Array[(Int, Int)] = []
  let root = eg.find(pred_cid)
  let nodes = eg.classes[root].nodes
  for i = 0; i < nodes.length(); i = i + 1 {
    match nodes[i] {
      NPredEqCol(a, b) => out.push((a, b))
      _ => ()
    }
  }
  out
}

fn find_single_col_index_pred(eg : EGraph, pred_cid : Int) -> Int {
  let root = eg.find(pred_cid)
  let nodes = eg.classes[root].nodes
  for i = 0; i < nodes.length(); i = i + 1 {
    match nodes[i] {
      NPredEqLit(c, _) | NPredLtLit(c, _) | NPredGtLit(c, _) => return c
      _ => ()
    }
  }
  -1
}

fn collect_rules_for_class(
  eg : EGraph,
  cid : Int,
  actions : Array[RewriteAction],
  enable_physical : Bool,
) -> Unit {
  let cls = eg.classes[cid]
  let nodes = cls.nodes
  let cdata = cls.data

  // Lattice-driven simplifications
  if !cdata.is_pred && cdata.is_empty {
    actions.push(UnionNode(cid, NEmpty(cdata.col_mask)))
  }

  for i = 0; i < nodes.length(); i = i + 1 {
    match nodes[i] {
      // ---- Predicate Algebra Rules ----
      NPredEqCol(a, b) => {
        if a == b {
          actions.push(UnionNode(cid, NPredTrue))
        } else if a > b {
          actions.push(UnionNode(cid, NPredEqCol(b, a)))
        }
      }
      NPredAnd(a, b) => {
        let ra = eg.find(a)
        let rb = eg.find(b)
        if ra == rb {
          actions.push(UnionExisting(cid, ra))
        }
        // Commutativity
        if ra != rb {
          actions.push(UnionNode(cid, NPredAnd(rb, ra)))
        }
        let da = eg.classes[ra].data
        let db = eg.classes[rb].data
        if da.is_const_true {
          actions.push(UnionExisting(cid, rb))
        }
        if db.is_const_true {
          actions.push(UnionExisting(cid, ra))
        }
        if da.is_empty || db.is_empty {
          actions.push(UnionNode(cid, NPredFalse))
        }
        // Associativity (bounded)
        let an = eg.classes[ra].nodes
        for j = 0; j < an.length(); j = j + 1 {
          match an[j] {
            NPredAnd(x, y) => actions.push(PredAssocLR(cid, x, y, rb))
            _ => ()
          }
        }
        let bn = eg.classes[rb].nodes
        for j = 0; j < bn.length(); j = j + 1 {
          match bn[j] {
            NPredAnd(x, y) => actions.push(PredAssocRL(cid, ra, x, y))
            _ => ()
          }
        }
      }
      NPredOr(a, b) => {
        let ra = eg.find(a)
        let rb = eg.find(b)
        if ra == rb {
          actions.push(UnionExisting(cid, ra))
        } else {
          actions.push(UnionNode(cid, NPredOr(rb, ra)))
        }
        let da = eg.classes[ra].data
        let db = eg.classes[rb].data
        if da.is_const_true || db.is_const_true {
          actions.push(UnionNode(cid, NPredTrue))
        }
        if da.is_empty {
          actions.push(UnionExisting(cid, rb))
        }
        if db.is_empty {
          actions.push(UnionExisting(cid, ra))
        }
      }
      NPredNot(a) => {
        let ra = eg.find(a)
        let da = eg.classes[ra].data
        if da.is_const_true {
          actions.push(UnionNode(cid, NPredFalse))
        } else if da.is_empty {
          actions.push(UnionNode(cid, NPredTrue))
        }
        let an = eg.classes[ra].nodes
        for j = 0; j < an.length(); j = j + 1 {
          match an[j] {
            NPredNot(inner) => actions.push(UnionExisting(cid, inner))
            _ => ()
          }
        }
      }

      // ---- Filter Rules ----
      NFilter(p, c) => {
        let rp = eg.find(p)
        let rc = eg.find(c)
        let pd = eg.classes[rp].data
        let cd = eg.classes[rc].data

        // Rule: Filter(True, X) -> X ; Filter(False, X) -> Empty
        if pd.is_const_true {
          actions.push(UnionExisting(cid, rc))
        }
        if pd.is_empty || cd.is_empty {
          actions.push(UnionNode(cid, NEmpty(cd.col_mask)))
        }

        // Rule: Filter(And(p1, p2), X) -> Filter(p1, Filter(p2, X))
        let pnodes = eg.classes[rp].nodes
        for j = 0; j < pnodes.length(); j = j + 1 {
          match pnodes[j] {
            NPredAnd(p1, p2) => actions.push(FilterSplit(cid, p1, p2, rc))
            _ => ()
          }
        }

        // Inspect child class nodes for pushdown / fusion / index scan
        let cnodes = eg.classes[rc].nodes
        for j = 0; j < cnodes.length(); j = j + 1 {
          match cnodes[j] {
            NFilter(p2, grand) => {
              let rp2 = eg.find(p2)
              if rp == rp2 {
                // Idempotent filter: Filter(p, Filter(p, X)) -> Filter(p, X)
                actions.push(UnionExisting(cid, rc))
              } else {
                // Filter fusion & commutativity
                actions.push(FilterFuse(cid, rp, rp2, grand))
                actions.push(FilterSwap(cid, rp, rp2, grand))
              }
            }
            NInnerJoin(jp, l, r) => {
              let rl = eg.find(l)
              let rr = eg.find(r)
              let lmask = eg.classes[rl].data.col_mask
              let rmask = eg.classes[rr].data.col_mask
              if pd.col_mask != 0UL && mask_subset(pd.col_mask, lmask) {
                actions.push(FilterPushLeft(cid, rp, jp, rl, rr))
              } else if pd.col_mask != 0UL && mask_subset(pd.col_mask, rmask) {
                actions.push(FilterPushRight(cid, rp, jp, rl, rr))
              } else if (pd.col_mask & lmask) != 0UL && (pd.col_mask & rmask) != 0UL {
                // Filter spanning both sides of join -> absorb into join predicate!
                let eqs = find_eq_cols(eg, rp)
                if eqs.length() > 0 {
                  actions.push(FilterAbsorbJoin(cid, rp, jp, rl, rr))
                }
              }
            }
            NProject(m, grand) => {
              if mask_subset(pd.col_mask, m) {
                actions.push(FilterPushProj(cid, rp, m, grand))
              }
            }
            NAggregate(gm, ac, op, grand) => {
              // Filter referencing only grouping keys pushes cleanly below Aggregate!
              if pd.col_mask != 0UL && mask_subset(pd.col_mask, gm) {
                actions.push(FilterPushAgg(cid, rp, gm, ac, op, grand))
              }
            }
            NUnion(l, r) => {
              actions.push(FilterPushUnion(cid, rp, l, r))
            }
            NScan(tbl) => {
              if enable_physical {
                let idx_col = find_single_col_index_pred(eg, rp)
                if idx_col >= 0 && eg.catalog.is_indexed(tbl, idx_col) {
                  actions.push(UnionNode(cid, NIndexScan(tbl, idx_col, rp)))
                }
              }
            }
            _ => ()
          }
        }
      }

      // ---- Projection Rules ----
      NProject(m, c) => {
        let rc = eg.find(c)
        let cd = eg.classes[rc].data
        if m == cd.col_mask {
          actions.push(UnionExisting(cid, rc))
        }
        if cd.is_empty {
          actions.push(UnionNode(cid, NEmpty(m)))
        }
        let cnodes = eg.classes[rc].nodes
        for j = 0; j < cnodes.length(); j = j + 1 {
          match cnodes[j] {
            NProject(m2, grand) => {
              if mask_subset(m, m2) {
                actions.push(UnionNode(cid, NProject(m, grand)))
              }
            }
            NInnerJoin(jp, l, r) => {
              let rl = eg.find(l)
              let rr = eg.find(r)
              let pmask = eg.classes[eg.find(jp)].data.col_mask
              let lmask = eg.classes[rl].data.col_mask
              let rmask = eg.classes[rr].data.col_mask
              let need_l = (m | pmask) & lmask
              let need_r = (m | pmask) & rmask
              if need_l != 0UL && need_r != 0UL && (need_l != lmask || need_r != rmask) {
                actions.push(ProjectPushJoin(cid, m, jp, rl, rr, need_l, need_r))
              }
            }
            _ => ()
          }
        }
      }

      // ---- Join Reordering (Commutativity & Associativity) + Physical Join Rules ----
      NInnerJoin(p, l, r) => {
        let rp = eg.find(p)
        let rl = eg.find(l)
        let rr = eg.find(r)
        let ld = eg.classes[rl].data
        let rd = eg.classes[rr].data
        let pd = eg.classes[rp].data

        if pd.is_empty || ld.is_empty || rd.is_empty {
          actions.push(UnionNode(cid, NEmpty(ld.col_mask | rd.col_mask)))
        } else {
          // Join Commutativity: Join(p, L, R) -> Join(p, R, L)
          actions.push(UnionNode(cid, NInnerJoin(rp, rr, rl)))

          // Join Left-to-Right Associativity: Join(p1, Join(p2, A, B), C) -> Join(p2, A, Join(p1, B, C))
          // Legal whenever p1 only references cols(B) | cols(C) and p2 references cols(A) | cols(B) | cols(C)
          let lnodes = eg.classes[rl].nodes
          for j = 0; j < lnodes.length(); j = j + 1 {
            match lnodes[j] {
              NInnerJoin(p2, a, b) => {
                let ra = eg.find(a)
                let rb = eg.find(b)
                let bmask = eg.classes[rb].data.col_mask
                let cmask = rd.col_mask
                if pd.col_mask != 0UL && mask_subset(pd.col_mask, bmask | cmask) {
                  actions.push(JoinAssocLR(cid, rp, eg.find(p2), ra, rb, rr))
                }
              }
              _ => ()
            }
          }

          // Join Right-to-Left Associativity: Join(p1, A, Join(p2, B, C)) -> Join(p2, Join(p1, A, B), C)
          let rnodes = eg.classes[rr].nodes
          for j = 0; j < rnodes.length(); j = j + 1 {
            match rnodes[j] {
              NInnerJoin(p2, b, c_id) => {
                let rb = eg.find(b)
                let rc_id = eg.find(c_id)
                let amask = ld.col_mask
                let bmask = eg.classes[rb].data.col_mask
                if pd.col_mask != 0UL && mask_subset(pd.col_mask, amask | bmask) {
                  actions.push(JoinAssocRL(cid, rp, eg.find(p2), rl, rb, rc_id))
                }
              }
              _ => ()
            }
          }

          // Physical Join Implementations
          if enable_physical {
            let eqs = find_eq_cols(eg, rp)
            // 1. Physical HashJoin (build=L, probe=R; commutativity ensures both build orders exist!)
            actions.push(UnionNode(cid, NHashJoin(rp, rl, rr)))

            // 2. Physical MergeJoin & IndexNestedLoopJoin for equi-join predicates
            for k = 0; k < eqs.length(); k = k + 1 {
              let (c1, c2) = eqs[k]
              let (lcol, rcol) = if (ld.col_mask & col_bit(c1)) != 0UL && (rd.col_mask & col_bit(c2)) != 0UL {
                (c1, c2)
              } else if (ld.col_mask & col_bit(c2)) != 0UL && (rd.col_mask & col_bit(c1)) != 0UL {
                (c2, c1)
              } else {
                (-1, -1)
              }
              if lcol >= 0 && rcol >= 0 {
                if ld.sorted_col == lcol && rd.sorted_col == rcol {
                  actions.push(UnionNode(cid, NMergeJoin(rp, rl, rr)))
                } else {
                  actions.push(MakeMergeJoinSorted(cid, rp, lcol, rcol, rl, rr))
                }
                // Check IndexNestedLoopJoin when right child is a base table scan with index on rcol
                for j = 0; j < rnodes.length(); j = j + 1 {
                  match rnodes[j] {
                    NScan(tbl) => {
                      if eg.catalog.is_indexed(tbl, rcol) && ld.est_rows <= 50000.0 {
                        actions.push(UnionNode(cid, NINLJoin(rp, rl, tbl, rcol)))
                      }
                    }
                    _ => ()
                  }
                }
              }
            }
          }
        }
      }

      // ---- SemiJoin Pushdown ----
      NSemiJoin(sp, l, s) => {
        let rsp = eg.find(sp)
        let rl = eg.find(l)
        let rs = eg.find(s)
        let sp_mask = eg.classes[rsp].data.col_mask
        let s_mask = eg.classes[rs].data.col_mask
        let lnodes = eg.classes[rl].nodes
        for j = 0; j < lnodes.length(); j = j + 1 {
          match lnodes[j] {
            NInnerJoin(jp, jl, jr) => {
              let rjl = eg.find(jl)
              let jl_mask = eg.classes[rjl].data.col_mask
              if mask_subset(sp_mask, jl_mask | s_mask) {
                actions.push(SemiPushJoin(cid, rsp, jp, rjl, jr, rs))
              }
            }
            _ => ()
          }
        }
      }

      // ---- Sort Redundancy Elimination ----
      NSort(sc, _, c) => {
        let rc = eg.find(c)
        let cd = eg.classes[rc].data
        if cd.sorted_col == sc || cd.is_empty {
          actions.push(UnionExisting(cid, rc))
        }
        let cnodes = eg.classes[rc].nodes
        for j = 0; j < cnodes.length(); j = j + 1 {
          match cnodes[j] {
            NSort(_, _, grand) => actions.push(UnionNode(cid, NSort(sc, true, grand)))
            _ => ()
          }
        }
      }

      // ---- Limit Pushdown into Union ----
      NLimit(n, c) => {
        let rc = eg.find(c)
        let cnodes = eg.classes[rc].nodes
        for j = 0; j < cnodes.length(); j = j + 1 {
          match cnodes[j] {
            NUnion(l, r) => actions.push(LimitPushUnion(cid, n, l, r))
            _ => ()
          }
        }
      }

      _ => ()
    }
  }
}

fn apply_action(eg : EGraph, act : RewriteAction) -> Bool {
  match act {
    UnionExisting(c1, c2) => eg.union(c1, c2)
    UnionNode(cid, node) => {
      let nid = eg.add(node)
      eg.union(cid, nid)
    }
    JoinAssocLR(cid, p1, p2, a, b, c) => {
      let inner = eg.add(NInnerJoin(p1, b, c))
      let outer = eg.add(NInnerJoin(p2, a, inner))
      eg.union(cid, outer)
    }
    JoinAssocRL(cid, p1, p2, a, b, c) => {
      let inner = eg.add(NInnerJoin(p1, a, b))
      let outer = eg.add(NInnerJoin(p2, inner, c))
      eg.union(cid, outer)
    }
    FilterPushLeft(cid, fp, jp, l, r) => {
      let fl = eg.add(NFilter(fp, l))
      let jn = eg.add(NInnerJoin(jp, fl, r))
      eg.union(cid, jn)
    }
    FilterPushRight(cid, fp, jp, l, r) => {
      let fr = eg.add(NFilter(fp, r))
      let jn = eg.add(NInnerJoin(jp, l, fr))
      eg.union(cid, jn)
    }
    FilterAbsorbJoin(cid, fp, jp, l, r) => {
      let comb = eg.add(NPredAnd(jp, fp))
      let jn = eg.add(NInnerJoin(comb, l, r))
      eg.union(cid, jn)
    }
    FilterSplit(cid, p1, p2, child) => {
      let inner = eg.add(NFilter(p2, child))
      let outer = eg.add(NFilter(p1, inner))
      eg.union(cid, outer)
    }
    FilterFuse(cid, p1, p2, child) => {
      let comb = eg.add(NPredAnd(p1, p2))
      let flt = eg.add(NFilter(comb, child))
      eg.union(cid, flt)
    }
    FilterSwap(cid, p1, p2, child) => {
      let inner = eg.add(NFilter(p1, child))
      let outer = eg.add(NFilter(p2, inner))
      eg.union(cid, outer)
    }
    FilterPushProj(cid, fp, mask, child) => {
      let flt = eg.add(NFilter(fp, child))
      let prj = eg.add(NProject(mask, flt))
      eg.union(cid, prj)
    }
    FilterPushAgg(cid, fp, gm, ac, op, child) => {
      let flt = eg.add(NFilter(fp, child))
      let agg = eg.add(NAggregate(gm, ac, op, flt))
      eg.union(cid, agg)
    }
    FilterPushUnion(cid, fp, l, r) => {
      let fl = eg.add(NFilter(fp, l))
      let fr = eg.add(NFilter(fp, r))
      let un = eg.add(NUnion(fl, fr))
      eg.union(cid, un)
    }
    ProjectPushJoin(cid, m, jp, l, r, ml, mr) => {
      let pl = if ml == eg.classes[eg.find(l)].data.col_mask { l } else { eg.add(NProject(ml, l)) }
      let pr = if mr == eg.classes[eg.find(r)].data.col_mask { r } else { eg.add(NProject(mr, r)) }
      let jn = eg.add(NInnerJoin(jp, pl, pr))
      let top = eg.add(NProject(m, jn))
      eg.union(cid, top)
    }
    LimitPushUnion(cid, n, l, r) => {
      let ll = eg.add(NLimit(n, l))
      let lr = eg.add(NLimit(n, r))
      let un = eg.add(NUnion(ll, lr))
      let top = eg.add(NLimit(n, un))
      eg.union(cid, top)
    }
    SemiPushJoin(cid, sp, jp, l, r, s) => {
      let sm = eg.add(NSemiJoin(sp, l, s))
      let jn = eg.add(NInnerJoin(jp, sm, r))
      eg.union(cid, jn)
    }
    MakeMergeJoinSorted(cid, jp, c1, c2, l, r) => {
      let sl = if eg.classes[eg.find(l)].data.sorted_col == c1 { l } else { eg.add(NSort(c1, true, l)) }
      let sr = if eg.classes[eg.find(r)].data.sorted_col == c2 { r } else { eg.add(NSort(c2, true, r)) }
      let mj = eg.add(NMergeJoin(jp, sl, sr))
      eg.union(cid, mj)
    }
    PredAssocLR(cid, a, b, c) => {
      let inner = eg.add(NPredAnd(b, c))
      let outer = eg.add(NPredAnd(a, inner))
      eg.union(cid, outer)
    }
    PredAssocRL(cid, a, b, c) => {
      let inner = eg.add(NPredAnd(a, b))
      let outer = eg.add(NPredAnd(inner, c))
      eg.union(cid, outer)
    }
  }
}

priv struct SatStats {
  iterations : Int
  rules_fired : Int
  saturated : Bool
}

fn saturate(eg : EGraph, max_iters : Int, node_limit : Int) -> SatStats {
  let mut iter = 0
  let mut total_fired = 0
  let mut saturated = false

  // Phase 1: Logical + Physical Equality Saturation loop
  while iter < max_iters {
    let actions : Array[RewriteAction] = []
    let enable_phys = iter >= 2 || iter == max_iters - 1
    let n_classes = eg.classes.length()
    for i = 0; i < n_classes; i = i + 1 {
      if eg.uf_parent[i] == i {
        collect_rules_for_class(eg, i, actions, enable_phys)
      }
    }

    let mut changed = false
    for i = 0; i < actions.length(); i = i + 1 {
      if eg.total_nodes >= node_limit {
        break
      }
      if apply_action(eg, actions[i]) {
        changed = true
        total_fired = total_fired + 1
      }
    }

    eg.rebuild()
    iter = iter + 1
    if !changed && enable_phys {
      saturated = true
      break
    }
    if eg.total_nodes >= node_limit {
      // One final physical-operator pass if we hit logical budget early
      if !enable_phys {
        let phys_actions : Array[RewriteAction] = []
        for i = 0; i < eg.classes.length(); i = i + 1 {
          if eg.uf_parent[i] == i {
            collect_rules_for_class(eg, i, phys_actions, true)
          }
        }
        for i = 0; i < phys_actions.length(); i = i + 1 {
          let _ = apply_action(eg, phys_actions[i])
        }
        eg.rebuild()
      }
      break
    }
  }

  { iterations: iter, rules_fired: total_fired, saturated }
}
