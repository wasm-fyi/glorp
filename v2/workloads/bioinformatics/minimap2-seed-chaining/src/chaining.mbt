pub struct Chain {
  rid : Int
  is_rev : Int
  score : Double
  ref_start : Int
  ref_end : Int
  q_start : Int
  q_end : Int
  num_anchors : Int
  is_primary : Bool
  mapq : Int
}

fn log2_pure(x_in : Double) -> Double {
  if x_in <= 1.0 {
    return 0.0
  }
  let mut x = x_in
  let mut exp2 = 0
  while x >= 2.0 {
    x = x * 0.5
    exp2 = exp2 + 1
  }
  let y = (x - 1.0) / (x + 1.0)
  let y2 = y * y
  let lnx = 2.0 * y * (1.0 + y2 * (1.0 / 3.0 + y2 * (1.0 / 5.0 + y2 / 7.0)))
  let inv_ln2 = 1.4426950408889634
  exp2.to_double() + lnx * inv_ln2
}

/// Minimap2 collinear anchor chaining DP with concave gap penalty
pub fn chain_anchors(anchors : Array[Anchor]) -> Array[Chain] {
  let chains : Array[Chain] = []
  let total = anchors.length()
  if total == 0 {
    return chains
  }

  let max_dist_x = 4000
  let max_dist_y = 4000
  let bw = 450
  let max_skip = 25
  let min_chain_score = 38.0
  let avg_qspan = KMER_K.to_double()

  // Process each contiguous (rid, is_rev) group independently
  let mut g_start = 0
  while g_start < total {
    let rid = anchors[g_start].rid
    let is_rev = anchors[g_start].is_rev
    let mut g_end = g_start + 1
    while g_end < total && anchors[g_end].rid == rid && anchors[g_end].is_rev == is_rev {
      g_end = g_end + 1
    }

    let n = g_end - g_start
    let f = FixedArray::make(n, 0.0)
    let p = FixedArray::make(n, -1)

    for i = 0; i < n; i = i + 1 {
      let ai = anchors[g_start + i]
      let mut best_f = ai.span.to_double()
      let mut best_p = -1
      let mut n_skip = 0

      let mut j = i - 1
      while j >= 0 {
        let aj = anchors[g_start + j]
        let dr = ai.ref_pos - aj.ref_pos
        if dr == 0 {
          j = j - 1
          continue
        }
        if dr > max_dist_x {
          break
        }
        let dq = ai.query_pos - aj.query_pos
        if dq <= 0 || dq > max_dist_y {
          j = j - 1
          continue
        }
        let dd = if dr >= dq { dr - dq } else { dq - dr }
        if dd > bw {
          j = j - 1
          continue
        }

        let min_step = if dr < dq { dr } else { dq }
        let alpha = if min_step < ai.span { min_step } else { ai.span }
        let gap_pen = if dd == 0 {
          0.0
        } else {
          0.01 * avg_qspan * dd.to_double() + 0.5 * log2_pure(dd.to_double())
        }
        let sc = f[j] + alpha.to_double() - gap_pen
        if sc > best_f {
          best_f = sc
          best_p = j
          if n_skip > 0 {
            n_skip = n_skip - 1
          }
        } else {
          n_skip = n_skip + 1
          if n_skip > max_skip {
            break
          }
        }
        j = j - 1
      }
      f[i] = best_f
      p[i] = best_p
    }

    // Collect candidate endpoints >= min_chain_score and sort descending
    let order : Array[Int] = []
    for i = 0; i < n; i = i + 1 {
      if f[i] >= min_chain_score {
        order.push(i)
      }
    }
    order.sort_by(fn(ia, ib) {
      if f[ia] > f[ib] {
        -1
      } else if f[ia] < f[ib] {
        1
      } else {
        ia - ib
      }
    })

    let used = FixedArray::make(n, false)
    for oi = 0; oi < order.length(); oi = oi + 1 {
      let end_idx = order[oi]
      if used[end_idx] {
        continue
      }
      // Backtrack chain and ensure no anchor is already consumed by a stronger chain
      let path : Array[Int] = []
      let mut cur = end_idx
      let mut collision = false
      while cur >= 0 {
        if used[cur] {
          collision = true
          break
        }
        path.push(cur)
        cur = p[cur]
      }
      if collision || path.length() < 2 {
        continue
      }
      for pi = 0; pi < path.length(); pi = pi + 1 {
        used[path[pi]] = true
      }
      let first_idx = path[path.length() - 1]
      let a_first = anchors[g_start + first_idx]
      let a_last = anchors[g_start + end_idx]
      chains.push({
        rid,
        is_rev,
        score: f[end_idx],
        ref_start: a_first.ref_pos - a_first.span + 1,
        ref_end: a_last.ref_pos,
        q_start: a_first.query_pos - a_first.span + 1,
        q_end: a_last.query_pos,
        num_anchors: path.length(),
        is_primary: false,
        mapq: 0,
      })
    }

    g_start = g_end
  }

  if chains.length() == 0 {
    return chains
  }

  // Sort all chains across contigs/strands by descending DP score and label primary/secondary + MAPQ
  chains.sort_by(fn(a, b) {
    if a.score > b.score {
      -1
    } else if a.score < b.score {
      1
    } else {
      a.rid - b.rid
    }
  })

  let best_score = chains[0].score
  let sec_score = if chains.length() > 1 { chains[1].score } else { 0.0 }
  let ratio = if best_score > 0.0 { sec_score / best_score } else { 1.0 }
  let raw_mapq = (40.0 * (1.0 - ratio) * log2_pure(chains[0].num_anchors.to_double() + 1.0) * 0.25).to_int()
  let clamped_mapq = if raw_mapq < 0 { 0 } else if raw_mapq > 60 { 60 } else { raw_mapq }

  let out : Array[Chain] = []
  for i = 0; i < chains.length(); i = i + 1 {
    let c = chains[i]
    let pri = i == 0
    out.push({
      rid: c.rid,
      is_rev: c.is_rev,
      score: c.score,
      ref_start: c.ref_start,
      ref_end: c.ref_end,
      q_start: c.q_start,
      q_end: c.q_end,
      num_anchors: c.num_anchors,
      is_primary: pri,
      mapq: if pri { clamped_mapq } else { 0 },
    })
  }
  out
}
