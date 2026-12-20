// ============================================================================
// TPC-H Inspired Relational Catalog, Column Bitmasks & Selectivity Statistics
// ============================================================================

// Table IDs (0..7)
let tbl_region : Int = 0
let tbl_nation : Int = 1
let tbl_supplier : Int = 2
let tbl_customer : Int = 3
let tbl_part : Int = 4
let tbl_partsupp : Int = 5
let tbl_orders : Int = 6
let tbl_lineitem : Int = 7

// Global Column IDs (0..31) — bitmask fits cleanly in UInt64
// Region (0..1)
let col_r_regionkey : Int = 0
let col_r_name : Int = 1
// Nation (2..4)
let col_n_nationkey : Int = 2
let col_n_regionkey : Int = 3
let col_n_name : Int = 4
// Supplier (5..8)
let col_s_suppkey : Int = 5
let col_s_nationkey : Int = 6
let col_s_acctbal : Int = 7
let col_s_name : Int = 8
// Customer (9..12)
let col_c_custkey : Int = 9
let col_c_nationkey : Int = 10
let col_c_mktsegment : Int = 11
let col_c_acctbal : Int = 12
// Part (13..16)
let col_p_partkey : Int = 13
let col_p_type : Int = 14
let col_p_size : Int = 15
let col_p_retailprice : Int = 16
// PartSupp (17..20)
let col_ps_partkey : Int = 17
let col_ps_suppkey : Int = 18
let col_ps_availqty : Int = 19
let col_ps_supplycost : Int = 20
// Orders (21..25)
let col_o_orderkey : Int = 21
let col_o_custkey : Int = 22
let col_o_orderstatus : Int = 23
let col_o_orderdate : Int = 24
let col_o_totalprice : Int = 25
// LineItem (26..31)
let col_l_orderkey : Int = 26
let col_l_partkey : Int = 27
let col_l_suppkey : Int = 28
let col_l_shipdate : Int = 29
let col_l_discount : Int = 30
let col_l_extendedprice : Int = 31

fn col_bit(c : Int) -> UInt64 {
  1UL << c
}

fn popcount_u64(x : UInt64) -> Int {
  let mut v = x
  let mut cnt = 0
  while v != 0UL {
    v = v & (v - 1UL)
    cnt = cnt + 1
  }
  cnt
}

fn mask_subset(sub : UInt64, sup : UInt64) -> Bool {
  (sub & sup) == sub
}

priv struct TableStat {
  rows : Double
  row_width : Int
  cols : UInt64
  indexed_cols : UInt64
  sorted_col : Int // physical clustering order (-1 if heap)
}

priv struct Catalog {
  tables : Array[TableStat]
  col_ndv : Array[Double]
}

fn build_catalog() -> Catalog {
  let tables : Array[TableStat] = [
    {
      rows: 5.0,
      row_width: 48,
      cols: col_bit(col_r_regionkey) | col_bit(col_r_name),
      indexed_cols: col_bit(col_r_regionkey),
      sorted_col: col_r_regionkey,
    },
    {
      rows: 25.0,
      row_width: 56,
      cols: col_bit(col_n_nationkey) | col_bit(col_n_regionkey) | col_bit(col_n_name),
      indexed_cols: col_bit(col_n_nationkey) | col_bit(col_n_regionkey),
      sorted_col: col_n_nationkey,
    },
    {
      rows: 10000.0,
      row_width: 112,
      cols: col_bit(col_s_suppkey) | col_bit(col_s_nationkey) | col_bit(col_s_acctbal) | col_bit(col_s_name),
      indexed_cols: col_bit(col_s_suppkey) | col_bit(col_s_nationkey),
      sorted_col: col_s_suppkey,
    },
    {
      rows: 150000.0,
      row_width: 128,
      cols: col_bit(col_c_custkey) | col_bit(col_c_nationkey) | col_bit(col_c_mktsegment) | col_bit(col_c_acctbal),
      indexed_cols: col_bit(col_c_custkey) | col_bit(col_c_mktsegment) | col_bit(col_c_nationkey),
      sorted_col: col_c_custkey,
    },
    {
      rows: 200000.0,
      row_width: 120,
      cols: col_bit(col_p_partkey) | col_bit(col_p_type) | col_bit(col_p_size) | col_bit(col_p_retailprice),
      indexed_cols: col_bit(col_p_partkey) | col_bit(col_p_size) | col_bit(col_p_type),
      sorted_col: col_p_partkey,
    },
    {
      rows: 800000.0,
      row_width: 96,
      cols: col_bit(col_ps_partkey) | col_bit(col_ps_suppkey) | col_bit(col_ps_availqty) | col_bit(col_ps_supplycost),
      indexed_cols: col_bit(col_ps_partkey) | col_bit(col_ps_suppkey),
      sorted_col: col_ps_partkey,
    },
    {
      rows: 1500000.0,
      row_width: 104,
      cols: col_bit(col_o_orderkey) | col_bit(col_o_custkey) | col_bit(col_o_orderstatus) | col_bit(col_o_orderdate) | col_bit(col_o_totalprice),
      indexed_cols: col_bit(col_o_orderkey) | col_bit(col_o_custkey) | col_bit(col_o_orderdate),
      sorted_col: col_o_orderkey,
    },
    {
      rows: 6000000.0,
      row_width: 136,
      cols: col_bit(col_l_orderkey) | col_bit(col_l_partkey) | col_bit(col_l_suppkey) | col_bit(col_l_shipdate) | col_bit(col_l_discount) | col_bit(col_l_extendedprice),
      indexed_cols: col_bit(col_l_orderkey) | col_bit(col_l_partkey) | col_bit(col_l_suppkey) | col_bit(col_l_shipdate),
      sorted_col: col_l_orderkey,
    },
  ]

  let col_ndv : Array[Double] = [
    5.0, 5.0,                             // region
    25.0, 5.0, 25.0,                      // nation
    10000.0, 25.0, 8000.0, 10000.0,       // supplier
    150000.0, 25.0, 5.0, 100000.0,        // customer
    200000.0, 150.0, 50.0, 20000.0,       // part
    200000.0, 10000.0, 9999.0, 50000.0,   // partsupp
    1500000.0, 100000.0, 3.0, 2400.0, 500000.0, // orders
    1500000.0, 200000.0, 10000.0, 2500.0, 11.0, 900000.0, // lineitem
  ]

  { tables, col_ndv }
}

fn Catalog::is_indexed(self : Catalog, tbl : Int, col : Int) -> Bool {
  if tbl < 0 || tbl >= self.tables.length() || col < 0 || col >= 32 {
    false
  } else {
    (self.tables[tbl].indexed_cols & col_bit(col)) != 0UL
  }
}

fn Catalog::ndv(self : Catalog, col : Int) -> Double {
  if col < 0 || col >= self.col_ndv.length() {
    100.0
  } else {
    self.col_ndv[col]
  }
}

// Deterministic fast log2 approximation (pure IEEE-754 loop, bit-exact across V8 & Wasmtime)
fn det_log2(x : Double) -> Double {
  if x <= 1.0 {
    return 1.0
  }
  let mut v = x
  let mut k = 0.0
  while v >= 2.0 {
    v = v * 0.5
    k = k + 1.0
  }
  // Linear + quadratic interpolation on [1.0, 2.0)
  let t = v - 1.0
  k + t * (1.4426950408889634 - 0.4426950408889634 * t)
}

fn fnv_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}
