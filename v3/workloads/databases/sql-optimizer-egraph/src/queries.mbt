// ============================================================================
// Suite of Realistic Analytical SQL Queries (TPC-H Inspired Multi-Way Joins)
// ============================================================================

// Q1 (TPC-H Q3 style): Customer x Orders x LineItem with unpushed composite filters & projection
fn query_tpch_q3() -> RelExpr {
  let join_co = EInnerJoin(
    EPredEqCol(col_c_custkey, col_o_custkey),
    EScan(tbl_customer),
    EScan(tbl_orders),
  )
  let join_col = EInnerJoin(
    EPredEqCol(col_o_orderkey, col_l_orderkey),
    join_co,
    EScan(tbl_lineitem),
  )
  // Unpushed composite predicate sitting above the 3-way join!
  let pred = EPredAnd(
    EPredAnd(
      EPredEqLit(col_c_mktsegment, 2),
      EPredLtLit(col_o_orderdate, 12),
    ),
    EPredGtLit(col_l_shipdate, 18),
  )
  let filtered = EFilter(pred, join_col)
  let agg = EAggregate(
    col_bit(col_l_orderkey) | col_bit(col_o_orderdate),
    col_l_extendedprice,
    agg_sum,
    filtered,
  )
  ELimit(20, ESort(col_o_orderdate, true, agg))
}

// Q2 (TPC-H Q5 style): 5-way chain join Region -> Nation -> Customer -> Orders -> LineItem
// Intentionally ordered worst-first (LineItem x Orders x Customer x Nation x Region)
// so join associativity + commutativity + filter pushdown must completely reorder it!
fn query_tpch_q5_five_way() -> RelExpr {
  let j1 = EInnerJoin(
    EPredEqCol(col_l_orderkey, col_o_orderkey),
    EScan(tbl_lineitem),
    EScan(tbl_orders),
  )
  let j2 = EInnerJoin(
    EPredEqCol(col_o_custkey, col_c_custkey),
    j1,
    EScan(tbl_customer),
  )
  let j3 = EInnerJoin(
    EPredEqCol(col_c_nationkey, col_n_nationkey),
    j2,
    EScan(tbl_nation),
  )
  let j4 = EInnerJoin(
    EPredEqCol(col_n_regionkey, col_r_regionkey),
    j3,
    EScan(tbl_region),
  )
  let pred = EPredAnd(
    EPredAnd(EPredEqLit(col_r_name, 3), EPredGtLit(col_o_orderdate, 15)),
    EPredLtLit(col_l_discount, 5),
  )
  let flt = EFilter(pred, j4)
  EAggregate(col_bit(col_n_name), col_l_extendedprice, agg_sum, flt)
}

// Q3: Part x PartSupp x Supplier x Nation with redundant nested projections & filters
fn query_supply_chain_proj() -> RelExpr {
  let j1 = EInnerJoin(
    EPredEqCol(col_p_partkey, col_ps_partkey),
    EScan(tbl_part),
    EScan(tbl_partsupp),
  )
  let j2 = EInnerJoin(
    EPredEqCol(col_ps_suppkey, col_s_suppkey),
    j1,
    EScan(tbl_supplier),
  )
  let j3 = EInnerJoin(
    EPredEqCol(col_s_nationkey, col_n_nationkey),
    j2,
    EScan(tbl_nation),
  )
  // Stacked projections and redundant predicates
  let wide_mask = col_bit(col_p_partkey) | col_bit(col_p_size) | col_bit(col_p_type) |
    col_bit(col_ps_supplycost) | col_bit(col_s_acctbal) | col_bit(col_n_name)
  let tight_mask = col_bit(col_p_partkey) | col_bit(col_ps_supplycost) | col_bit(col_n_name)
  let p = EPredAnd(
    EPredAnd(EPredEqLit(col_p_size, 15), EPredEqLit(col_p_type, 7)),
    EPredAnd(EPredEqLit(col_n_name, 4), EPredNot(EPredNot(EPredTrue))),
  )
  let f = EFilter(p, EProject(wide_mask, j3))
  EProject(tight_mask, f)
}

// Q4: Sort-Merge Join opportunity (Orders & LineItem already clustered on orderkey!)
fn query_merge_join_orders() -> RelExpr {
  let j = EInnerJoin(
    EPredEqCol(col_o_orderkey, col_l_orderkey),
    EFilter(EPredEqLit(col_o_orderstatus, 1), EScan(tbl_orders)),
    EFilter(EPredGtLit(col_l_shipdate, 22), EScan(tbl_lineitem)),
  )
  // Redundant sort on already-clustered key
  ESort(col_o_orderkey, true, EProject(col_bit(col_o_orderkey) | col_bit(col_l_extendedprice), j))
}

// Q5: Semi-Join Pushdown + Filter-Below-Aggregate optimization
fn query_semijoin_agg_push() -> RelExpr {
  let j = EInnerJoin(
    EPredEqCol(col_o_custkey, col_c_custkey),
    EScan(tbl_orders),
    EScan(tbl_customer),
  )
  let sj = ESemiJoin(
    EPredEqCol(col_o_orderkey, col_l_orderkey),
    j,
    EFilter(EPredLtLit(col_l_discount, 3), EScan(tbl_lineitem)),
  )
  let agg = EAggregate(
    col_bit(col_c_nationkey) | col_bit(col_o_orderstatus),
    col_o_totalprice,
    agg_sum,
    sj,
  )
  // Filter on grouping key sitting above Aggregate!
  EFilter(EPredEqLit(col_c_nationkey, 9), agg)
}

// Q6: Union + Filter Pushdown + Limit Pushdown + Empty-Branch Collapse
fn query_union_limit_empty() -> RelExpr {
  let branch_a = EInnerJoin(
    EPredEqCol(col_s_nationkey, col_n_nationkey),
    EScan(tbl_supplier),
    EScan(tbl_nation),
  )
  let branch_b = EFilter(
    EPredAnd(EPredEqLit(col_s_suppkey, 100), EPredFalse),
    EInnerJoin(
      EPredEqCol(col_s_nationkey, col_n_nationkey),
      EScan(tbl_supplier),
      EScan(tbl_nation),
    ),
  )
  let branch_c = EInnerJoin(
    EPredEqCol(col_s_nationkey, col_n_nationkey),
    EFilter(EPredGtLit(col_s_acctbal, 10), EScan(tbl_supplier)),
    EScan(tbl_nation),
  )
  let un = EUnion(branch_a, EUnion(branch_b, branch_c))
  ELimit(50, EFilter(EPredEqLit(col_n_regionkey, 2), un))
}

// Q7: 4-way Star Join (LineItem fact table joined with Part, Supplier, Orders)
// Tests IndexNestedLoopJoin & bushy vs left-deep join trees under tight memory!
fn query_star_four_way() -> RelExpr {
  let j1 = EInnerJoin(
    EPredEqCol(col_l_partkey, col_p_partkey),
    EScan(tbl_lineitem),
    EScan(tbl_part),
  )
  let j2 = EInnerJoin(
    EPredEqCol(col_l_suppkey, col_s_suppkey),
    j1,
    EScan(tbl_supplier),
  )
  let j3 = EInnerJoin(
    EPredEqCol(col_l_orderkey, col_o_orderkey),
    j2,
    EScan(tbl_orders),
  )
  let p = EPredAnd(
    EPredAnd(EPredEqLit(col_p_partkey, 42), EPredEqLit(col_s_nationkey, 11)),
    EPredEqLit(col_o_orderdate, 800),
  )
  EProject(
    col_bit(col_l_orderkey) | col_bit(col_p_retailprice) | col_bit(col_s_acctbal) | col_bit(col_l_extendedprice),
    EFilter(p, j3),
  )
}

// Q8: Filter-to-Join-Predicate absorption (cross join converted into equi-join!)
fn query_cross_to_equijoin() -> RelExpr {
  let cross = EInnerJoin(
    EPredTrue,
    EFilter(EPredEqLit(col_c_mktsegment, 1), EScan(tbl_customer)),
    EScan(tbl_nation),
  )
  let absorbed = EFilter(
    EPredAnd(
      EPredEqCol(col_c_nationkey, col_n_nationkey),
      EPredOr(EPredEqLit(col_n_regionkey, 4), EPredFalse),
    ),
    cross,
  )
  EProject(col_bit(col_c_custkey) | col_bit(col_n_name), absorbed)
}

fn build_query_suite() -> Array[RelExpr] {
  [
    query_tpch_q3(),
    query_tpch_q5_five_way(),
    query_supply_chain_proj(),
    query_merge_join_orders(),
    query_semijoin_agg_push(),
    query_union_limit_empty(),
    query_star_four_way(),
    query_cross_to_equijoin(),
  ]
}
