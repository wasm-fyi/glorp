struct RelationStat {
  id : Int
  base_rows : Double
  filter_sel : Double
  row_width : Double
  has_index_mask : Int // bitmask of interesting orders supported by an index
  sorted_order : Int // 0 = unsorted, 1..4 = interesting order id on base scan
}

struct JoinEdge {
  left_rel : Int
  right_rel : Int
  left_ndv : Double
  right_ndv : Double
  left_order : Int // interesting order id of left join key (0 = none)
  right_order : Int // interesting order id of right join key (0 = none)
  corr_group : Int // correlation damping group id
  is_pk_fk : Bool
}

struct QueryGraph {
  num_rels : Int
  num_orders : Int // interesting orders: 0 (any/unsorted) .. num_orders-1
  mem_budget_tuples : Double
  rels : Array[RelationStat]
  edges : Array[JoinEdge]
  adj : Array[Int] // bitmask of neighbor relations for each relation
}

fn build_adj(num_rels : Int, edges : Array[JoinEdge]) -> Array[Int] {
  let adj = Array::make(num_rels, 0)
  for i = 0; i < edges.length(); i = i + 1 {
    let e = edges[i]
    adj[e.left_rel] = adj[e.left_rel] | (1 << e.right_rel)
    adj[e.right_rel] = adj[e.right_rel] | (1 << e.left_rel)
  }
  adj
}

fn xorshift64_q(state : UInt64) -> UInt64 {
  let mut x = state
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  x
}

// Query 1: 12-relation TPC-H / Snowflake Data Warehouse Schema
// Fact tables (lineitem, orders, part_supp) joined with multi-level dimensions
fn build_snowflake_query(mem_budget : Double) -> QueryGraph {
  let rels : Array[RelationStat] = [
    { id: 0, base_rows: 600000.0, filter_sel: 0.18, row_width: 96.0, has_index_mask: 0b0110, sorted_order: 1 }, // lineitem
    { id: 1, base_rows: 150000.0, filter_sel: 0.35, row_width: 72.0, has_index_mask: 0b0011, sorted_order: 1 }, // orders
    { id: 2, base_rows: 80000.0, filter_sel: 0.55, row_width: 56.0, has_index_mask: 0b0100, sorted_order: 2 },  // partsupp
    { id: 3, base_rows: 20000.0, filter_sel: 0.12, row_width: 64.0, has_index_mask: 0b0100, sorted_order: 2 },  // part
    { id: 4, base_rows: 15000.0, filter_sel: 0.25, row_width: 60.0, has_index_mask: 0b0010, sorted_order: 3 },  // customer
    { id: 5, base_rows: 1000.0, filter_sel: 0.40, row_width: 48.0, has_index_mask: 0b1000, sorted_order: 3 },   // supplier
    { id: 6, base_rows: 25.0, filter_sel: 0.20, row_width: 32.0, has_index_mask: 0b0001, sorted_order: 0 },     // nation_cust
    { id: 7, base_rows: 25.0, filter_sel: 0.20, row_width: 32.0, has_index_mask: 0b0001, sorted_order: 0 },     // nation_supp
    { id: 8, base_rows: 5.0, filter_sel: 0.40, row_width: 24.0, has_index_mask: 0b0001, sorted_order: 0 },      // region_cust
    { id: 9, base_rows: 5.0, filter_sel: 0.40, row_width: 24.0, has_index_mask: 0b0001, sorted_order: 0 },      // region_supp
    { id: 10, base_rows: 2557.0, filter_sel: 0.08, row_width: 40.0, has_index_mask: 0b0010, sorted_order: 0 },  // dim_date
    { id: 11, base_rows: 12000.0, filter_sel: 0.30, row_width: 52.0, has_index_mask: 0b0100, sorted_order: 0 }, // promo_event
  ]
  let edges : Array[JoinEdge] = [
    { left_rel: 0, right_rel: 1, left_ndv: 150000.0, right_ndv: 150000.0, left_order: 1, right_order: 1, corr_group: 0, is_pk_fk: true },
    { left_rel: 0, right_rel: 2, left_ndv: 80000.0, right_ndv: 80000.0, left_order: 2, right_order: 2, corr_group: 1, is_pk_fk: true },
    { left_rel: 0, right_rel: 3, left_ndv: 20000.0, right_ndv: 20000.0, left_order: 2, right_order: 2, corr_group: 1, is_pk_fk: true },
    { left_rel: 0, right_rel: 5, left_ndv: 1000.0, right_ndv: 1000.0, left_order: 3, right_order: 3, corr_group: 2, is_pk_fk: true },
    { left_rel: 2, right_rel: 3, left_ndv: 20000.0, right_ndv: 20000.0, left_order: 2, right_order: 2, corr_group: 1, is_pk_fk: true },
    { left_rel: 2, right_rel: 5, left_ndv: 1000.0, right_ndv: 1000.0, left_order: 3, right_order: 3, corr_group: 2, is_pk_fk: true },
    { left_rel: 1, right_rel: 4, left_ndv: 15000.0, right_ndv: 15000.0, left_order: 3, right_order: 3, corr_group: 3, is_pk_fk: true },
    { left_rel: 1, right_rel: 10, left_ndv: 2557.0, right_ndv: 2557.0, left_order: 1, right_order: 0, corr_group: 4, is_pk_fk: true },
    { left_rel: 4, right_rel: 6, left_ndv: 25.0, right_ndv: 25.0, left_order: 0, right_order: 0, corr_group: 3, is_pk_fk: true },
    { left_rel: 6, right_rel: 8, left_ndv: 5.0, right_ndv: 5.0, left_order: 0, right_order: 0, corr_group: 3, is_pk_fk: true },
    { left_rel: 5, right_rel: 7, left_ndv: 25.0, right_ndv: 25.0, left_order: 0, right_order: 0, corr_group: 2, is_pk_fk: true },
    { left_rel: 7, right_rel: 9, left_ndv: 5.0, right_ndv: 5.0, left_order: 0, right_order: 0, corr_group: 2, is_pk_fk: true },
    { left_rel: 3, right_rel: 11, left_ndv: 4000.0, right_ndv: 12000.0, left_order: 2, right_order: 0, corr_group: 5, is_pk_fk: false },
    { left_rel: 6, right_rel: 7, left_ndv: 25.0, right_ndv: 25.0, left_order: 0, right_order: 0, corr_group: 6, is_pk_fk: false },
  ]
  {
    num_rels: 12,
    num_orders: 4,
    mem_budget_tuples: mem_budget,
    rels,
    edges,
    adj: build_adj(12, edges),
  }
}

// Query 2: 14-relation Chain + Cross-Shortcuts (classic DPccp stress test with bushy optima)
fn build_chain_shortcut_query(seed : UInt64, mem_budget : Double) -> QueryGraph {
  let num_rels = 14
  let rels : Array[RelationStat] = []
  let mut rng = seed
  for i = 0; i < num_rels; i = i + 1 {
    rng = xorshift64_q(rng)
    let log_scale = 2 + (rng % 5UL).to_int()
    let mut rows = 100.0
    for _k = 0; _k < log_scale; _k = _k + 1 {
      rows = rows * 4.5
    }
    let sel = 0.08 + ((rng >> 8) % 75UL).to_double() / 100.0
    let width = 32.0 + ((rng >> 16) % 80UL).to_double()
    let ord = if i % 3 == 0 { 1 } else if i % 3 == 1 { 2 } else { 0 }
    let idx_mask = if (rng & 3UL) == 0UL { 0b0111 } else { 0b0010 }
    rels.push({
      id: i,
      base_rows: rows,
      filter_sel: sel,
      row_width: width,
      has_index_mask: idx_mask,
      sorted_order: ord,
    })
  }
  let edges : Array[JoinEdge] = []
  // Backbone chain 0-1-2-...-13
  for i = 0; i < num_rels - 1; i = i + 1 {
    rng = xorshift64_q(rng)
    let ndv = 500.0 + ((rng >> 4) % 45000UL).to_double()
    edges.push({
      left_rel: i,
      right_rel: i + 1,
      left_ndv: ndv,
      right_ndv: ndv * 1.15,
      left_order: (i % 3) + 1,
      right_order: (i % 3) + 1,
      corr_group: i / 3,
      is_pk_fk: (i & 1) == 0,
    })
  }
  // Bushy-encouraging shortcuts & 4-cycles
  let shortcuts = [(0, 3), (2, 6), (4, 9), (7, 11), (10, 13), (1, 12)]
  for k = 0; k < shortcuts.length(); k = k + 1 {
    let (u, v) = shortcuts[k]
    rng = xorshift64_q(rng)
    let ndv = 1200.0 + ((rng >> 5) % 24000UL).to_double()
    edges.push({
      left_rel: u,
      right_rel: v,
      left_ndv: ndv,
      right_ndv: ndv,
      left_order: (k % 3) + 1,
      right_order: (k % 3) + 1,
      corr_group: 6 + k,
      is_pk_fk: false,
    })
  }
  {
    num_rels,
    num_orders: 4,
    mem_budget_tuples: mem_budget,
    rels,
    edges,
    adj: build_adj(num_rels, edges),
  }
}

// Query 3: 10-relation Dense Clique-Cluster (JOB-like multi-predicate social/citation graph)
fn build_dense_cluster_query(mem_budget : Double) -> QueryGraph {
  let num_rels = 10
  let rels : Array[RelationStat] = []
  let mut rng = 0x517CC1B727220A95UL
  for i = 0; i < num_rels; i = i + 1 {
    rng = xorshift64_q(rng)
    let rows = if i < 2 {
      220000.0 + (rng % 80000UL).to_double()
    } else if i < 6 {
      18000.0 + (rng % 14000UL).to_double()
    } else {
      900.0 + (rng % 2200UL).to_double()
    }
    let sel = 0.05 + ((rng >> 10) % 60UL).to_double() / 100.0
    rels.push({
      id: i,
      base_rows: rows,
      filter_sel: sel,
      row_width: 48.0 + (i * 8).to_double(),
      has_index_mask: if i % 2 == 0 { 0b0110 } else { 0b0011 },
      sorted_order: (i % 3) + 1,
    })
  }
  let edges : Array[JoinEdge] = []
  // Two 5-cliques joined by 3 bridge edges
  for c = 0; c < 2; c = c + 1 {
    let base = c * 5
    for a = 0; a < 5; a = a + 1 {
      for b = a + 1; b < 5; b = b + 1 {
        rng = xorshift64_q(rng)
        let ndv = 800.0 + (rng % 19000UL).to_double()
        edges.push({
          left_rel: base + a,
          right_rel: base + b,
          left_ndv: ndv,
          right_ndv: ndv * 1.08,
          left_order: ((a + b) % 3) + 1,
          right_order: ((a + b) % 3) + 1,
          corr_group: c * 4 + (a % 3),
          is_pk_fk: a == 0,
        })
      }
    }
  }
  let bridges = [(0, 5), (2, 7), (4, 9)]
  for k = 0; k < bridges.length(); k = k + 1 {
    let (u, v) = bridges[k]
    edges.push({
      left_rel: u,
      right_rel: v,
      left_ndv: 6500.0 + (k * 1200).to_double(),
      right_ndv: 7200.0 + (k * 900).to_double(),
      left_order: (k % 3) + 1,
      right_order: (k % 3) + 1,
      corr_group: 10 + k,
      is_pk_fk: false,
    })
  }
  {
    num_rels,
    num_orders: 4,
    mem_budget_tuples: mem_budget,
    rels,
    edges,
    adj: build_adj(num_rels, edges),
  }
}

// Query 4: 13-relation Hybrid Star-Chain BI Query with skewed filters
fn build_hybrid_bi_query(mem_budget : Double) -> QueryGraph {
  let num_rels = 13
  let rels : Array[RelationStat] = []
  let mut rng = 0x9E3779B97F4A7C15UL
  for i = 0; i < num_rels; i = i + 1 {
    rng = xorshift64_q(rng)
    let rows = if i == 0 || i == 6 {
      450000.0
    } else if i <= 3 || (i >= 7 && i <= 9) {
      35000.0 + (rng % 15000UL).to_double()
    } else {
      400.0 + (rng % 1800UL).to_double()
    }
    let sel = if i == 1 || i == 8 { 0.03 } else { 0.25 + ((rng >> 6) % 50UL).to_double() / 100.0 }
    rels.push({
      id: i,
      base_rows: rows,
      filter_sel: sel,
      row_width: 40.0 + ((rng >> 12) % 64UL).to_double(),
      has_index_mask: 0b0111,
      sorted_order: i % 4,
    })
  }
  let pairs = [
    (0, 1), (0, 2), (0, 3), (0, 4), (0, 5),
    (0, 6),
    (6, 7), (6, 8), (6, 9), (6, 10), (6, 11),
    (1, 12), (7, 12), (4, 10), (5, 11), (2, 8),
  ]
  let edges : Array[JoinEdge] = []
  for k = 0; k < pairs.length(); k = k + 1 {
    let (u, v) = pairs[k]
    rng = xorshift64_q(rng)
    let ndv = 400.0 + (rng % 32000UL).to_double()
    edges.push({
      left_rel: u,
      right_rel: v,
      left_ndv: ndv,
      right_ndv: ndv,
      left_order: (k % 3) + 1,
      right_order: (k % 3) + 1,
      corr_group: k % 5,
      is_pk_fk: u == 0 || u == 6,
    })
  }
  {
    num_rels,
    num_orders: 4,
    mem_budget_tuples: mem_budget,
    rels,
    edges,
    adj: build_adj(num_rels, edges),
  }
}
