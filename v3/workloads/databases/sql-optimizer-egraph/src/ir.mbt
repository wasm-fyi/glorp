// ============================================================================
// Relational Algebra & Predicate E-Node IR (WasmGC ADTs)
// ============================================================================

// Aggregate function codes
let agg_sum : Int = 1
let agg_count : Int = 2
let agg_avg : Int = 3
let agg_min : Int = 4

// ENode lives directly inside WasmGC E-Classes; children are canonical EClassIds.
priv enum ENode {
  // Relational logical & physical operators
  NScan(Int)                              // table_id
  NIndexScan(Int, Int, Int)               // table_id, idx_col, pred_id
  NFilter(Int, Int)                       // pred_id, child_id
  NProject(UInt64, Int)                   // col_mask, child_id
  NInnerJoin(Int, Int, Int)               // pred_id, left_id, right_id
  NHashJoin(Int, Int, Int)                // pred_id, build_id, probe_id
  NMergeJoin(Int, Int, Int)               // pred_id, left_id, right_id
  NINLJoin(Int, Int, Int, Int)            // pred_id, outer_id, inner_tbl, inner_idx_col
  NSemiJoin(Int, Int, Int)                // pred_id, left_id, right_id
  NAggregate(UInt64, Int, Int, Int)       // group_mask, agg_col, agg_op, child_id
  NSort(Int, Bool, Int)                   // sort_col, asc, child_id
  NLimit(Int, Int)                        // limit_n, child_id
  NUnion(Int, Int)                        // left_id, right_id
  NEmpty(UInt64)                          // col_mask
  // Predicate algebra nodes (co-saturated inside the same e-graph!)
  NPredTrue
  NPredFalse
  NPredEqCol(Int, Int)                    // col_a, col_b
  NPredEqLit(Int, Int)                    // col, lit_val
  NPredLtLit(Int, Int)                    // col, lit_val
  NPredGtLit(Int, Int)                    // col, lit_val
  NPredAnd(Int, Int)                      // lhs_pred, rhs_pred
  NPredOr(Int, Int)                       // lhs_pred, rhs_pred
  NPredNot(Int)                           // inner_pred
} derive(Eq, Hash)

fn ENode::is_predicate(self : ENode) -> Bool {
  match self {
    NPredTrue
    | NPredFalse
    | NPredEqCol(_, _)
    | NPredEqLit(_, _)
    | NPredLtLit(_, _)
    | NPredGtLit(_, _)
    | NPredAnd(_, _)
    | NPredOr(_, _)
    | NPredNot(_) => true
    _ => false
  }
}

fn ENode::children(self : ENode) -> Array[Int] {
  match self {
    NScan(_) | NEmpty(_) | NPredTrue | NPredFalse | NPredEqCol(_, _) | NPredEqLit(_, _) | NPredLtLit(_, _) | NPredGtLit(_, _) => []
    NIndexScan(_, _, p) => [p]
    NFilter(p, c) => [p, c]
    NProject(_, c) => [c]
    NInnerJoin(p, l, r) | NHashJoin(p, l, r) | NMergeJoin(p, l, r) | NSemiJoin(p, l, r) => [p, l, r]
    NINLJoin(p, o, _, _) => [p, o]
    NAggregate(_, _, _, c) => [c]
    NSort(_, _, c) => [c]
    NLimit(_, c) => [c]
    NUnion(l, r) => [l, r]
    NPredAnd(a, b) | NPredOr(a, b) => [a, b]
    NPredNot(a) => [a]
  }
}

fn ENode::tag_id(self : ENode) -> UInt64 {
  match self {
    NScan(t) => 101UL ^ (t.to_uint64() * 31UL)
    NIndexScan(t, c, _) => 102UL ^ (t.to_uint64() * 31UL) ^ (c.to_uint64() * 131UL)
    NFilter(_, _) => 103UL
    NProject(m, _) => 104UL ^ m
    NInnerJoin(_, _, _) => 105UL
    NHashJoin(_, _, _) => 106UL
    NMergeJoin(_, _, _) => 107UL
    NINLJoin(_, _, t, c) => 108UL ^ (t.to_uint64() * 31UL) ^ (c.to_uint64() * 131UL)
    NSemiJoin(_, _, _) => 109UL
    NAggregate(gm, ac, op, _) => 110UL ^ gm ^ (ac.to_uint64() * 17UL) ^ (op.to_uint64() * 97UL)
    NSort(sc, asc, _) => 111UL ^ (sc.to_uint64() * 29UL) ^ (if asc { 1UL } else { 2UL })
    NLimit(n, _) => 112UL ^ n.to_uint64()
    NUnion(_, _) => 113UL
    NEmpty(m) => 114UL ^ m
    NPredTrue => 201UL
    NPredFalse => 202UL
    NPredEqCol(a, b) => 203UL ^ (a.to_uint64() * 37UL) ^ (b.to_uint64() * 73UL)
    NPredEqLit(c, v) => 204UL ^ (c.to_uint64() * 37UL) ^ (v.to_uint64() * 73UL)
    NPredLtLit(c, v) => 205UL ^ (c.to_uint64() * 37UL) ^ (v.to_uint64() * 73UL)
    NPredGtLit(c, v) => 206UL ^ (c.to_uint64() * 37UL) ^ (v.to_uint64() * 73UL)
    NPredAnd(_, _) => 207UL
    NPredOr(_, _) => 208UL
    NPredNot(_) => 209UL
  }
}

// Concrete tree AST for constructing input SQL queries
priv enum RelExpr {
  EScan(Int)
  EFilter(RelExpr, RelExpr)
  EProject(UInt64, RelExpr)
  EInnerJoin(RelExpr, RelExpr, RelExpr)
  ESemiJoin(RelExpr, RelExpr, RelExpr)
  EAggregate(UInt64, Int, Int, RelExpr)
  ESort(Int, Bool, RelExpr)
  ELimit(Int, RelExpr)
  EUnion(RelExpr, RelExpr)
  EPredTrue
  EPredFalse
  EPredEqCol(Int, Int)
  EPredEqLit(Int, Int)
  EPredLtLit(Int, Int)
  EPredGtLit(Int, Int)
  EPredAnd(RelExpr, RelExpr)
  EPredOr(RelExpr, RelExpr)
  EPredNot(RelExpr)
}
