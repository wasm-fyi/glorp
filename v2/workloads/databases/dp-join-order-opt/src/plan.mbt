priv struct PlanSummary {
  valid : Bool
  total_cost : Double
  root_rows : Double
  tree_depth : Int
  bushy_nodes : Int
  hash_joins : Int
  grace_joins : Int
  merge_joins : Int
  inlj_joins : Int
  index_scans : Int
  seq_scans : Int
  sort_enforcers : Int
  signature : UInt64
}

fn fnv_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

fn inspect_plan_rec(
  dp : DPTable,
  mask : Int,
  order_id : Int,
  summary : PlanSummary,
  visited_leaves : Array[Int]
) -> (Int, Bool, UInt64, PlanSummary) {
  let entry = dp.entries[dp_idx(dp.num_orders, mask, order_id)]
  if !entry.valid {
    return (0, false, summary.signature, { ..summary, valid: false })
  }
  let mut sig = fnv_u64(summary.signature, mask.to_uint64())
  sig = fnv_u64(sig, order_id.to_uint64())
  match entry.op {
    SeqScan(rel) => {
      visited_leaves[0] = visited_leaves[0] | (1 << rel)
      sig = fnv_u64(sig, (0x100 + rel).to_uint64())
      (1, false, sig, { ..summary, seq_scans: summary.seq_scans + 1, signature: sig })
    }
    IndexScan(rel, ord) => {
      visited_leaves[0] = visited_leaves[0] | (1 << rel)
      sig = fnv_u64(sig, (0x200 + rel * 16 + ord).to_uint64())
      (1, false, sig, { ..summary, index_scans: summary.index_scans + 1, signature: sig })
    }
    HashJoin(l, r) => {
      let (dl, is_join_l, _s1, sum1) = inspect_plan_rec(dp, l, entry.left_order, { ..summary, signature: sig }, visited_leaves)
      let (dr, is_join_r, s2, sum2) = inspect_plan_rec(dp, r, entry.right_order, sum1, visited_leaves)
      let bushy = if is_join_l && is_join_r { 1 } else { 0 }
      let depth = 1 + (if dl > dr { dl } else { dr })
      let sf = fnv_u64(s2, 0x301UL)
      (depth, true, sf, {
        ..sum2,
        hash_joins: sum2.hash_joins + 1,
        bushy_nodes: sum2.bushy_nodes + bushy,
        signature: sf,
      })
    }
    GraceHashJoin(l, r) => {
      let (dl, is_join_l, _s1, sum1) = inspect_plan_rec(dp, l, entry.left_order, { ..summary, signature: sig }, visited_leaves)
      let (dr, is_join_r, s2, sum2) = inspect_plan_rec(dp, r, entry.right_order, sum1, visited_leaves)
      let bushy = if is_join_l && is_join_r { 1 } else { 0 }
      let depth = 1 + (if dl > dr { dl } else { dr })
      let sf = fnv_u64(s2, 0x302UL)
      (depth, true, sf, {
        ..sum2,
        grace_joins: sum2.grace_joins + 1,
        bushy_nodes: sum2.bushy_nodes + bushy,
        signature: sf,
      })
    }
    SortMergeJoin(l, r, ord, sl, sr) => {
      let (dl, is_join_l, _s1, sum1) = inspect_plan_rec(dp, l, entry.left_order, { ..summary, signature: sig }, visited_leaves)
      let (dr, is_join_r, s2, sum2) = inspect_plan_rec(dp, r, entry.right_order, sum1, visited_leaves)
      let bushy = if is_join_l && is_join_r { 1 } else { 0 }
      let depth = 1 + (if dl > dr { dl } else { dr })
      let sorts = (if sl { 1 } else { 0 }) + (if sr { 1 } else { 0 })
      let sf = fnv_u64(s2, (0x400 + ord).to_uint64())
      (depth, true, sf, {
        ..sum2,
        merge_joins: sum2.merge_joins + 1,
        sort_enforcers: sum2.sort_enforcers + sorts,
        bushy_nodes: sum2.bushy_nodes + bushy,
        signature: sf,
      })
    }
    IndexNLJoin(outer, inner) => {
      let (dl, is_join_l, _s1, sum1) = inspect_plan_rec(dp, outer, entry.left_order, { ..summary, signature: sig }, visited_leaves)
      let (dr, is_join_r, s2, sum2) = inspect_plan_rec(dp, inner, entry.right_order, sum1, visited_leaves)
      let bushy = if is_join_l && is_join_r { 1 } else { 0 }
      let depth = 1 + (if dl > dr { dl } else { dr })
      let sf = fnv_u64(s2, 0x501UL)
      (depth, true, sf, {
        ..sum2,
        inlj_joins: sum2.inlj_joins + 1,
        bushy_nodes: sum2.bushy_nodes + bushy,
        signature: sf,
      })
    }
  }
}

fn summarize_root_plan(qg : QueryGraph, dp : DPTable) -> PlanSummary {
  let full_mask = (1 << qg.num_rels) - 1
  let root = dp.entries[dp_idx(dp.num_orders, full_mask, 0)]
  let init : PlanSummary = {
    valid: root.valid,
    total_cost: root.cost,
    root_rows: root.rows,
    tree_depth: 0,
    bushy_nodes: 0,
    hash_joins: 0,
    grace_joins: 0,
    merge_joins: 0,
    inlj_joins: 0,
    index_scans: 0,
    seq_scans: 0,
    sort_enforcers: 0,
    signature: 14695981039346656037UL,
  }
  if !root.valid {
    return init
  }
  let leaves = [0]
  let (depth, _is_j, sig, final_sum) = inspect_plan_rec(dp, full_mask, 0, init, leaves)
  let all_covered = leaves[0] == full_mask
  {
    ..final_sum,
    valid: final_sum.valid && all_covered,
    tree_depth: depth,
    signature: sig,
  }
}
