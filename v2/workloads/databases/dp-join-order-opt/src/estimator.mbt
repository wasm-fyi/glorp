// Cost & Cardinality Estimator with Correlated Selectivity Damping and Interesting Orders

let seq_page_cost : Double = 1.0
let rand_page_cost : Double = 4.0
let cpu_tuple_cost : Double = 0.01
let cpu_hash_cost : Double = 0.018
let cpu_cmp_cost : Double = 0.012
let page_bytes : Double = 8192.0

fn approx_log2(x : Double) -> Double {
  if x <= 1.0 {
    return 0.0
  }
  let mut v = x
  let mut k = 0.0
  while v >= 2.0 {
    v = v * 0.5
    k = k + 1.0
  }
  // Linear + quadratic Taylor around 1.5 for [1, 2)
  let t = v - 1.0
  k + t * (1.442695 - 0.721347 * t + 0.480898 * t * t)
}

fn approx_sqrt(x : Double) -> Double {
  if x <= 0.0 {
    return 0.0
  }
  let mut g = if x > 1.0 { x * 0.5 } else { 1.0 }
  for _i = 0; _i < 10; _i = _i + 1 {
    g = 0.5 * (g + x / g)
  }
  g
}

priv struct SubsetCard {
  rows : Double
  width : Double
}

fn compute_subset_card(qg : QueryGraph, mask : Int) -> SubsetCard {
  let mut raw_rows = 1.0
  let mut width = 0.0
  for i = 0; i < qg.num_rels; i = i + 1 {
    if (mask & (1 << i)) != 0 {
      let r = qg.rels[i]
      let eff = r.base_rows * r.filter_sel
      raw_rows = raw_rows * (if eff < 1.0 { 1.0 } else { eff })
      width = width + r.row_width
    }
  }
  // Apply all induced join edges with correlation damping per corr_group
  let group_counts = Array::make(16, 0)
  let mut combined_sel = 1.0
  for i = 0; i < qg.edges.length(); i = i + 1 {
    let e = qg.edges[i]
    let both = (1 << e.left_rel) | (1 << e.right_rel)
    if (mask & both) == both {
      let max_ndv = if e.left_ndv > e.right_ndv { e.left_ndv } else { e.right_ndv }
      let base_sel = if max_ndv > 1.0 {
        if e.is_pk_fk { 1.0 / max_ndv } else { 0.85 / max_ndv }
      } else {
        1.0
      }
      let g = e.corr_group & 15
      let cnt = group_counts[g]
      group_counts[g] = cnt + 1
      let damped_sel = if cnt == 0 {
        base_sel
      } else if cnt == 1 {
        approx_sqrt(base_sel)
      } else {
        approx_sqrt(approx_sqrt(base_sel))
      }
      combined_sel = combined_sel * damped_sel
    }
  }
  let est = raw_rows * combined_sel
  { rows: if est < 1.0 { 1.0 } else { est }, width }
}

fn base_scan_cost(r : RelationStat, use_index : Bool) -> Double {
  let pages = (r.base_rows * r.row_width) / page_bytes
  let out_rows = r.base_rows * r.filter_sel
  if use_index {
    let idx_pages = (out_rows * 16.0) / page_bytes + approx_log2(r.base_rows)
    idx_pages * rand_page_cost * 0.45 + out_rows * (cpu_tuple_cost * 1.35)
  } else {
    pages * seq_page_cost + r.base_rows * cpu_tuple_cost
  }
}

fn sort_enforcer_cost(rows : Double, width : Double, mem_budget : Double) -> Double {
  if rows <= 1.0 {
    return 0.0
  }
  let nlogn = rows * approx_log2(rows) * cpu_cmp_cost
  if rows <= mem_budget {
    nlogn
  } else {
    // External merge sort spill I/O
    let pages = (rows * width) / page_bytes
    nlogn + 2.0 * pages * seq_page_cost
  }
}

fn hash_join_cost(
  build_rows : Double,
  build_width : Double,
  probe_rows : Double,
  out_rows : Double,
  mem_budget : Double
) -> (Double, Bool) {
  let build_cost = build_rows * cpu_hash_cost
  let probe_cost = probe_rows * (cpu_hash_cost * 1.15)
  let emit_cost = out_rows * cpu_tuple_cost
  if build_rows <= mem_budget {
    (build_cost + probe_cost + emit_cost, false)
  } else {
    // Grace Hash Join: partition + spill both sides to disk
    let spill_pages = ((build_rows * build_width) + (probe_rows * 48.0)) / page_bytes
    (build_cost + probe_cost + emit_cost + 2.0 * spill_pages * seq_page_cost, true)
  }
}

fn merge_join_cost(
  left_rows : Double,
  right_rows : Double,
  out_rows : Double
) -> Double {
  (left_rows + right_rows) * cpu_cmp_cost + out_rows * cpu_tuple_cost
}

fn index_nlj_cost(
  outer_rows : Double,
  inner_base_rows : Double,
  out_rows : Double
) -> Double {
  let tree_h = approx_log2(inner_base_rows)
  outer_rows * (tree_h * cpu_cmp_cost + 0.35 * rand_page_cost) + out_rows * cpu_tuple_cost
}
