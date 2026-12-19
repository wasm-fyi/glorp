#derive(Eq)
enum PhysOp {
  SeqScan(Int)
  IndexScan(Int, Int) // rel_id, order_id
  HashJoin(Int, Int) // build_mask, probe_mask
  GraceHashJoin(Int, Int) // build_mask, probe_mask
  SortMergeJoin(Int, Int, Int, Bool, Bool) // left_mask, right_mask, order_id, sort_left, sort_right
  IndexNLJoin(Int, Int) // outer_mask, inner_rel_mask
}

priv struct PlanEntry {
  valid : Bool
  mask : Int
  order_id : Int
  cost : Double
  rows : Double
  width : Double
  op : PhysOp
  left_order : Int
  right_order : Int
}

fn empty_entry() -> PlanEntry {
  {
    valid: false,
    mask: 0,
    order_id: 0,
    cost: 1.0e30,
    rows: 0.0,
    width: 0.0,
    op: SeqScan(-1),
    left_order: 0,
    right_order: 0,
  }
}

priv struct DPTable {
  num_orders : Int
  entries : Array[PlanEntry]
}

fn new_dp_table(num_rels : Int, num_orders : Int) -> DPTable {
  let total = (1 << num_rels) * num_orders
  {
    num_orders,
    entries: Array::make(total, empty_entry()),
  }
}

fn dp_idx(num_orders : Int, mask : Int, ord : Int) -> Int {
  mask * num_orders + ord
}

fn update_dp(dp : DPTable, cand : PlanEntry) -> Unit {
  let idx = dp_idx(dp.num_orders, cand.mask, cand.order_id)
  let cur = dp.entries[idx]
  if !cur.valid || cand.cost < cur.cost {
    dp.entries[idx] = cand
  }
  // Any sorted plan also satisfies unsorted order 0!
  if cand.order_id != 0 {
    let idx0 = dp_idx(dp.num_orders, cand.mask, 0)
    let cur0 = dp.entries[idx0]
    if !cur0.valid || cand.cost < cur0.cost {
      dp.entries[idx0] = { ..cand, order_id: 0 }
    }
  }
}

fn neighborhood_mask(qg : QueryGraph, s : Int) -> Int {
  let mut n = 0
  for i = 0; i < qg.num_rels; i = i + 1 {
    if (s & (1 << i)) != 0 {
      n = n | qg.adj[i]
    }
  }
  n & (s ^ ((1 << qg.num_rels) - 1))
}

fn has_edge_between(qg : QueryGraph, s1 : Int, s2 : Int) -> Bool {
  for i = 0; i < qg.num_rels; i = i + 1 {
    if (s1 & (1 << i)) != 0 && (qg.adj[i] & s2) != 0 {
      return true
    }
  }
  false
}

fn is_single_bit(x : Int) -> Bool {
  x != 0 && (x & (x - 1)) == 0
}

fn single_bit_index(x : Int) -> Int {
  let mut i = 0
  let mut v = x
  while v > 1 {
    v = v >> 1
    i = i + 1
  }
  i
}

priv struct DPContext {
  qg : QueryGraph
  dp : DPTable
  mut csg_cmp_count : Int
  mut eval_count : Int
  left_deep_only : Bool
}

fn evaluate_join_pair(ctx : DPContext, s1 : Int, s2 : Int) -> Unit {
  if !has_edge_between(ctx.qg, s1, s2) {
    return
  }
  if ctx.left_deep_only && !is_single_bit(s1) && !is_single_bit(s2) {
    return
  }
  ctx.csg_cmp_count = ctx.csg_cmp_count + 1
  let union_mask = s1 | s2
  let card = compute_subset_card(ctx.qg, union_mask)
  let p1_any = ctx.dp.entries[dp_idx(ctx.dp.num_orders, s1, 0)]
  let p2_any = ctx.dp.entries[dp_idx(ctx.dp.num_orders, s2, 0)]
  if !p1_any.valid || !p2_any.valid {
    return
  }

  // 1. HashJoin / GraceHashJoin (both build orientations)
  let (hj12_c, grace12) = hash_join_cost(p1_any.rows, p1_any.width, p2_any.rows, card.rows, ctx.qg.mem_budget_tuples)
  let total12 = p1_any.cost + p2_any.cost + hj12_c
  ctx.eval_count = ctx.eval_count + 1
  update_dp(ctx.dp, {
    valid: true,
    mask: union_mask,
    order_id: 0,
    cost: total12,
    rows: card.rows,
    width: card.width,
    op: if grace12 { GraceHashJoin(s1, s2) } else { HashJoin(s1, s2) },
    left_order: 0,
    right_order: 0,
  })

  let (hj21_c, grace21) = hash_join_cost(p2_any.rows, p2_any.width, p1_any.rows, card.rows, ctx.qg.mem_budget_tuples)
  let total21 = p1_any.cost + p2_any.cost + hj21_c
  ctx.eval_count = ctx.eval_count + 1
  update_dp(ctx.dp, {
    valid: true,
    mask: union_mask,
    order_id: 0,
    cost: total21,
    rows: card.rows,
    width: card.width,
    op: if grace21 { GraceHashJoin(s2, s1) } else { HashJoin(s2, s1) },
    left_order: 0,
    right_order: 0,
  })

  // 2. SortMergeJoin on matching join edge orders
  let mut tried_orders = 0
  for i = 0; i < ctx.qg.edges.length(); i = i + 1 {
    let e = ctx.qg.edges[i]
    let m_l = 1 << e.left_rel
    let m_r = 1 << e.right_rel
    let matches = ((s1 & m_l) != 0 && (s2 & m_r) != 0) || ((s1 & m_r) != 0 && (s2 & m_l) != 0)
    if matches && e.left_order > 0 {
      let ord = e.left_order
      if (tried_orders & (1 << ord)) == 0 {
        tried_orders = tried_orders | (1 << ord)
        let p1_ord = ctx.dp.entries[dp_idx(ctx.dp.num_orders, s1, ord)]
        let p2_ord = ctx.dp.entries[dp_idx(ctx.dp.num_orders, s2, ord)]

        let (c1, u1, sort1) = if p1_ord.valid && p1_ord.cost <= p1_any.cost + sort_enforcer_cost(p1_any.rows, p1_any.width, ctx.qg.mem_budget_tuples) {
          (p1_ord.cost, ord, false)
        } else {
          (p1_any.cost + sort_enforcer_cost(p1_any.rows, p1_any.width, ctx.qg.mem_budget_tuples), 0, true)
        }
        let (c2, u2, sort2) = if p2_ord.valid && p2_ord.cost <= p2_any.cost + sort_enforcer_cost(p2_any.rows, p2_any.width, ctx.qg.mem_budget_tuples) {
          (p2_ord.cost, ord, false)
        } else {
          (p2_any.cost + sort_enforcer_cost(p2_any.rows, p2_any.width, ctx.qg.mem_budget_tuples), 0, true)
        }

        let mj_c = merge_join_cost(p1_any.rows, p2_any.rows, card.rows)
        ctx.eval_count = ctx.eval_count + 1
        update_dp(ctx.dp, {
          valid: true,
          mask: union_mask,
          order_id: ord,
          cost: c1 + c2 + mj_c,
          rows: card.rows,
          width: card.width,
          op: SortMergeJoin(s1, s2, ord, sort1, sort2),
          left_order: u1,
          right_order: u2,
        })
      }
    }
  }

  // 3. Index Nested Loop Join when one side is an indexed single relation
  if is_single_bit(s2) {
    let r2 = ctx.qg.rels[single_bit_index(s2)]
    if r2.has_index_mask != 0 && p1_any.rows <= 25000.0 {
      let inlj = index_nlj_cost(p1_any.rows, r2.base_rows, card.rows)
      ctx.eval_count = ctx.eval_count + 1
      update_dp(ctx.dp, {
        valid: true,
        mask: union_mask,
        order_id: 0,
        cost: p1_any.cost + inlj,
        rows: card.rows,
        width: card.width,
        op: IndexNLJoin(s1, s2),
        left_order: 0,
        right_order: 0,
      })
    }
  }
  if is_single_bit(s1) {
    let r1 = ctx.qg.rels[single_bit_index(s1)]
    if r1.has_index_mask != 0 && p2_any.rows <= 25000.0 {
      let inlj = index_nlj_cost(p2_any.rows, r1.base_rows, card.rows)
      ctx.eval_count = ctx.eval_count + 1
      update_dp(ctx.dp, {
        valid: true,
        mask: union_mask,
        order_id: 0,
        cost: p2_any.cost + inlj,
        rows: card.rows,
        width: card.width,
        op: IndexNLJoin(s2, s1),
        left_order: 0,
        right_order: 0,
      })
    }
  }
}

// Iterate all non-empty subsets of `avail` using Gosper/Knuth submask loop
fn emit_csg_cmp(ctx : DPContext, s1 : Int) -> Unit {
  let excl = s1 | ((s1 & -s1) - 1) // B_min(s1) | s1
  let all_mask = (1 << ctx.qg.num_rels) - 1
  let n_s1 = neighborhood_mask(ctx.qg, s1) & (excl ^ all_mask)
  let mut rem = n_s1
  while rem != 0 {
    let v = rem & -rem
    evaluate_join_pair(ctx, s1, v)
    enumerate_cmp_rec(ctx, s1, v, excl | n_s1)
    rem = rem ^ v
  }
}

fn enumerate_cmp_rec(ctx : DPContext, s1 : Int, s2 : Int, x : Int) -> Unit {
  let all_mask = (1 << ctx.qg.num_rels) - 1
  let n_s2 = neighborhood_mask(ctx.qg, s2) & (x ^ all_mask)
  if n_s2 == 0 {
    return
  }
  // Collect non-empty subsets of n_s2 and recurse
  // Note: iterate submasks in increasing numeric order via complement trick:
  // sub = (sub - n_s2) & n_s2? No, standard ascending submask iteration:
  // `let mut m = 0; while true { m = (m - n_s2) & n_s2; if m == 0 { break }; ... }`
  let mut m = 0
  while true {
    m = (m - n_s2) & n_s2
    if m == 0 {
      break
    }
    evaluate_join_pair(ctx, s1, s2 | m)
  }
  let mut m2 = 0
  while true {
    m2 = (m2 - n_s2) & n_s2
    if m2 == 0 {
      break
    }
    enumerate_cmp_rec(ctx, s1, s2 | m2, x | n_s2)
  }
}

fn emit_csg_rec(ctx : DPContext, s1 : Int, x : Int) -> Unit {
  let all_mask = (1 << ctx.qg.num_rels) - 1
  let n_s1 = neighborhood_mask(ctx.qg, s1) & (x ^ all_mask)
  if n_s1 == 0 {
    return
  }
  let mut m = 0
  while true {
    m = (m - n_s1) & n_s1
    if m == 0 {
      break
    }
    emit_csg_cmp(ctx, s1 | m)
  }
  let mut m2 = 0
  while true {
    m2 = (m2 - n_s1) & n_s1
    if m2 == 0 {
      break
    }
    emit_csg_rec(ctx, s1 | m2, x | n_s1)
  }
}

fn run_dpccp(qg : QueryGraph, left_deep_only : Bool) -> (DPTable, Int, Int) {
  let dp = new_dp_table(qg.num_rels, qg.num_orders)
  // Initialize single-relation base plans
  for i = 0; i < qg.num_rels; i = i + 1 {
    let r = qg.rels[i]
    let mask = 1 << i
    let out_rows = if r.base_rows * r.filter_sel < 1.0 { 1.0 } else { r.base_rows * r.filter_sel }
    update_dp(dp, {
      valid: true,
      mask,
      order_id: r.sorted_order,
      cost: base_scan_cost(r, false),
      rows: out_rows,
      width: r.row_width,
      op: SeqScan(i),
      left_order: 0,
      right_order: 0,
    })
    for ord = 1; ord < qg.num_orders; ord = ord + 1 {
      if (r.has_index_mask & (1 << ord)) != 0 {
        update_dp(dp, {
          valid: true,
          mask,
          order_id: ord,
          cost: base_scan_cost(r, true),
          rows: out_rows,
          width: r.row_width,
          op: IndexScan(i, ord),
          left_order: 0,
          right_order: 0,
        })
      }
    }
  }

  let ctx : DPContext = {
    qg,
    dp,
    csg_cmp_count: 0,
    eval_count: 0,
    left_deep_only,
  }

  // Main DPccp loop in reverse vertex order n-1 down to 0
  for i = qg.num_rels - 1; i >= 0; i = i - 1 {
    let s1 = 1 << i
    let b_i = (1 << (i + 1)) - 1 // {0..i}
    emit_csg_cmp(ctx, s1)
    emit_csg_rec(ctx, s1, b_i)
  }

  (dp, ctx.csg_cmp_count, ctx.eval_count)
}
