// ============================================================================
// Gotoh Affine-Gap Banded Sequence-to-Graph (POA / vg) Dynamic Programming
// ============================================================================
// Exercises WasmGC structs/arrays, typed function references (`ScoringModel`),
// and multi-value tuple returns across DAG multi-predecessor joins.

let neg_inf : Int = -1_000_000_000

struct ScoringModel {
  subst : (Byte, Byte) -> Int
  gap_pen : (Bool) -> Int // true = gap open+ext (first base), false = gap extend
}

struct SubgraphNode {
  sub_id : Int
  vg_node_id : Int
  row_start : Int
  row_len : Int
  local_preds : Array[Int] // predecessor sub_ids inside this banded subgraph
}

struct BandedDpGrid {
  sub_nodes : Array[SubgraphNode]
  row_sub : Array[Int]     // row -> sub_id
  row_off : Array[Int]     // row -> offset inside sub_node
  band_lo : Array[Int]     // inclusive min q in [1..qlen]
  band_hi : Array[Int]     // inclusive max q in [1..qlen]
  row_base : Array[Int]    // flat cell base offset per row
  m_dp : Array[Int]
  i_dp : Array[Int]
  d_dp : Array[Int]
  // Backtrack encoding:
  //   bt_m: (pred_idx << 3) | prev_state   (prev_state: 0=start, 1=M, 2=I, 3=D)
  //   bt_i: 1=from M, 2=from I
  //   bt_d: (pred_idx << 3) | prev_state   (prev_state: 1=M, 3=D)
  bt_m : Array[Int]
  bt_i : Array[Int]
  bt_d : Array[Int]
  qlen : Int
  best_score : Int
  best_row : Int
  best_state : Int
  cells_evaluated : Int
}

fn clamp_int(v : Int, lo : Int, hi : Int) -> Int {
  if v < lo {
    lo
  } else if v > hi {
    hi
  } else {
    v
  }
}

fn cell_idx(grid_row_base : Int, lo : Int, hi : Int, q : Int) -> Int {
  if q < lo || q > hi {
    -1
  } else {
    grid_row_base + (q - lo)
  }
}

/// Evaluate one DAG DP row `(sub_node, off)` inside its diagonal band,
/// returning a multi-value tuple `(row_best_qend_score, row_best_state, cells_done)`.
fn eval_banded_row(
  g_base : Byte,
  query : Bytes,
  qlen : Int,
  scoring : ScoringModel,
  row : Int,
  pred_rows : Array[Int],
  band_lo : Array[Int],
  band_hi : Array[Int],
  row_base : Array[Int],
  m_dp : Array[Int],
  i_dp : Array[Int],
  d_dp : Array[Int],
  bt_m : Array[Int],
  bt_i : Array[Int],
  bt_d : Array[Int],
) -> (Int, Int, Int) {
  let lo = band_lo[row]
  let hi = band_hi[row]
  if lo > hi {
    return (neg_inf, 1, 0)
  }
  let rbase = row_base[row]
  let gap_open = (scoring.gap_pen)(true)
  let gap_ext = (scoring.gap_pen)(false)
  let n_preds = pred_rows.length()
  let mut cells = 0

  for q = lo; q <= hi; q = q + 1 {
    let cidx = rbase + (q - lo)
    let sub_sc = (scoring.subst)(g_base, query[q - 1])

    // 1. Match / Mismatch state M(row, q)
    let mut best_m_prev = neg_inf
    let mut best_m_bt = 0
    if q == 1 {
      // Free semi-global start at any graph position
      best_m_prev = 0
      best_m_bt = 0
    }
    for pi = 0; pi < n_preds; pi = pi + 1 {
      let pr = pred_rows[pi]
      let pidx = cell_idx(row_base[pr], band_lo[pr], band_hi[pr], q - 1)
      if pidx >= 0 {
        let pm = m_dp[pidx]
        if pm > best_m_prev {
          best_m_prev = pm
          best_m_bt = (pi << 3) | 1
        }
        let pi_v = i_dp[pidx]
        if pi_v > best_m_prev {
          best_m_prev = pi_v
          best_m_bt = (pi << 3) | 2
        }
        let pd = d_dp[pidx]
        if pd > best_m_prev {
          best_m_prev = pd
          best_m_bt = (pi << 3) | 3
        }
      }
    }
    let m_val = if best_m_prev <= neg_inf / 2 {
      neg_inf
    } else {
      best_m_prev + sub_sc
    }
    m_dp[cidx] = m_val
    bt_m[cidx] = best_m_bt

    // 2. Deletion state D(row, q): advance in graph (from pred_row at same q)
    let mut best_d = neg_inf
    let mut best_d_bt = 0
    for pi = 0; pi < n_preds; pi = pi + 1 {
      let pr = pred_rows[pi]
      let pidx = cell_idx(row_base[pr], band_lo[pr], band_hi[pr], q)
      if pidx >= 0 {
        let from_m = m_dp[pidx] - gap_open
        if from_m > best_d {
          best_d = from_m
          best_d_bt = (pi << 3) | 1
        }
        let from_d = d_dp[pidx] - gap_ext
        if from_d > best_d {
          best_d = from_d
          best_d_bt = (pi << 3) | 3
        }
      }
    }
    d_dp[cidx] = best_d
    bt_d[cidx] = best_d_bt

    // 3. Insertion state I(row, q): advance in query (same row at q - 1)
    let mut best_i = neg_inf
    let mut best_i_bt = 0
    if q > lo {
      let prev_q = cidx - 1
      let from_m = m_dp[prev_q] - gap_open
      if from_m > best_i {
        best_i = from_m
        best_i_bt = 1
      }
      let from_i = i_dp[prev_q] - gap_ext
      if from_i > best_i {
        best_i = from_i
        best_i_bt = 2
      }
    }
    i_dp[cidx] = best_i
    bt_i[cidx] = best_i_bt

    cells = cells + 1
  }

  // Check if full query endpoint q == qlen lies in this row's band
  if qlen >= lo && qlen <= hi {
    let end_idx = rbase + (qlen - lo)
    let mut bsc = m_dp[end_idx]
    let mut bst = 1
    if i_dp[end_idx] > bsc {
      bsc = i_dp[end_idx]
      bst = 2
    }
    if d_dp[end_idx] > bsc {
      bsc = d_dp[end_idx]
      bst = 3
    }
    (bsc, bst, cells)
  } else {
    (neg_inf, 1, cells)
  }
}

/// Run Gotoh affine-gap banded POA/DAG alignment of `query` against the local
/// topological subgraph induced by `chain`.
fn run_banded_poa_align(
  vg : VgGraph,
  query : Bytes,
  chain : SeedChain,
  scoring : ScoringModel,
  band_half_width : Int,
) -> BandedDpGrid {
  let qlen = query.length()
  let n_vg = vg.topo_order.length()
  let t_lo = clamp_int(chain.start_topo - 5, 0, n_vg - 1)
  let t_hi = clamp_int(chain.end_topo + 5, 0, n_vg - 1)

  // Extract local topological subgraph
  let sub_nodes : Array[SubgraphNode] = Array::new(capacity=t_hi - t_lo + 1)
  let vg_to_sub : @hashmap.HashMap[Int, Int] = @hashmap.new(capacity=64)
  let mut total_rows = 0

  for ti = t_lo; ti <= t_hi; ti = ti + 1 {
    let nid = vg.topo_order[ti]
    let vnode = vg.nodes[nid]
    let sub_id = sub_nodes.length()
    let rlen = vnode.seq.length()
    let lpreds : Array[Int] = Array::new(capacity=vnode.preds.length())
    for pi = 0; pi < vnode.preds.length(); pi = pi + 1 {
      match vg_to_sub.get(vnode.preds[pi]) {
        Some(psub) => lpreds.push(psub)
        None => ()
      }
    }
    vg_to_sub.set(nid, sub_id)
    sub_nodes.push({
      sub_id,
      vg_node_id: nid,
      row_start: total_rows,
      row_len: rlen,
      local_preds: lpreds,
    })
    total_rows = total_rows + rlen
  }

  // Precompute diagonal band [band_lo[r] .. band_hi[r]] and compact cell offsets
  let row_sub = Array::make(total_rows, 0)
  let row_off = Array::make(total_rows, 0)
  let band_lo = Array::make(total_rows, 1)
  let band_hi = Array::make(total_rows, 0)
  let row_base = Array::make(total_rows, 0)

  let mut total_cells = 0
  for s = 0; s < sub_nodes.length(); s = s + 1 {
    let sn = sub_nodes[s]
    let vnode = vg.nodes[sn.vg_node_id]
    for off = 0; off < sn.row_len; off = off + 1 {
      let r = sn.row_start + off
      row_sub[r] = s
      row_off[r] = off
      // Expected query index 1..qlen along diagonal anchor (with allowance for indel coordinate spread)
      let g_min = vnode.min_coord + off
      let g_max = vnode.max_coord - sn.row_len + off
      let q_lo_est = g_min + chain.anchor_diag + 1 - band_half_width
      let q_hi_est = g_max + chain.anchor_diag + 1 + band_half_width
      let lo = clamp_int(q_lo_est, 1, qlen)
      let hi = clamp_int(q_hi_est, 0, qlen)
      row_base[r] = total_cells
      if lo <= hi {
        band_lo[r] = lo
        band_hi[r] = hi
        total_cells = total_cells + (hi - lo + 1)
      } else {
        band_lo[r] = 1
        band_hi[r] = 0
      }
    }
  }

  let alloc_cells = if total_cells > 0 { total_cells } else { 1 }
  let m_dp = Array::make(alloc_cells, neg_inf)
  let i_dp = Array::make(alloc_cells, neg_inf)
  let d_dp = Array::make(alloc_cells, neg_inf)
  let bt_m = Array::make(alloc_cells, 0)
  let bt_i = Array::make(alloc_cells, 0)
  let bt_d = Array::make(alloc_cells, 0)

  let mut best_score = neg_inf
  let mut best_row = -1
  let mut best_state = 1
  let mut cells_evaluated = 0

  let single_pred = Array::make(1, 0)
  let join_preds : Array[Int] = Array::new(capacity=4)

  // Sweep subgraph rows in exact topological order
  for s = 0; s < sub_nodes.length(); s = s + 1 {
    let sn = sub_nodes[s]
    let seq = vg.nodes[sn.vg_node_id].seq

    // Build predecessor row list for offset 0 (multi-predecessor DAG join!)
    join_preds.clear()
    for pi = 0; pi < sn.local_preds.length(); pi = pi + 1 {
      let ps = sub_nodes[sn.local_preds[pi]]
      join_preds.push(ps.row_start + ps.row_len - 1)
    }

    for off = 0; off < sn.row_len; off = off + 1 {
      let r = sn.row_start + off
      let preds_for_row = if off == 0 {
        join_preds
      } else {
        single_pred[0] = r - 1
        single_pred
      }
      let (row_sc, row_st, eval_cnt) = eval_banded_row(
        seq[off],
        query,
        qlen,
        scoring,
        r,
        preds_for_row,
        band_lo,
        band_hi,
        row_base,
        m_dp,
        i_dp,
        d_dp,
        bt_m,
        bt_i,
        bt_d,
      )
      cells_evaluated = cells_evaluated + eval_cnt
      if row_sc > best_score {
        best_score = row_sc
        best_row = r
        best_state = row_st
      }
    }
  }

  {
    sub_nodes,
    row_sub,
    row_off,
    band_lo,
    band_hi,
    row_base,
    m_dp,
    i_dp,
    d_dp,
    bt_m,
    bt_i,
    bt_d,
    qlen,
    best_score,
    best_row,
    best_state,
    cells_evaluated,
  }
}
