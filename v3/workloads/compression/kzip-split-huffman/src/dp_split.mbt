// KZIP Optimal Deflate Huffman Block-Splitting Dynamic Programmer

pub struct SplitPlan {
  cuts : Array[Int] // block boundary token indices: [0, c1, c2, ..., N]
  total_bits : Int
  single_block_bits : Int
}

pub fn solve_optimal_splits(
  tokens : Array[DeflateToken],
  granularity : Int,
) -> SplitPlan {
  let n = tokens.length()
  if n == 0 {
    return { cuts: [0], total_bits: 0, single_block_bits: 0 }
  }

  // Build candidate block boundaries every `granularity` tokens (plus N)
  let pts : Array[Int] = Array(capacity=n / granularity + 4)
  let mut p = 0
  while p < n {
    pts.push(p)
    p = p + granularity
  }
  pts.push(n)
  let m = pts.length() - 1 // number of atomic segments

  // Precompute per-segment histograms for O(1) segment range aggregation
  let seg_ll : Array[Array[Int]] = Array::makei(m, fn(_i) { Array::make(286, 0) })
  let seg_d : Array[Array[Int]] = Array::makei(m, fn(_i) { Array::make(30, 0) })
  let seg_extra = Array::make(m, 0)

  for s = 0; s < m; s = s + 1 {
    let a = pts[s]
    let b = pts[s + 1]
    let ll = seg_ll[s]
    let d = seg_d[s]
    let mut ex = 0
    for k = a; k < b; k = k + 1 {
      let tok = tokens[k]
      ll[tok.litlen] = ll[tok.litlen] + 1
      ex = ex + tok.len_ebits
      if tok.litlen >= 257 {
        d[tok.dist_sym] = d[tok.dist_sym] + 1
        ex = ex + tok.dist_ebits
      }
    }
    seg_extra[s] = ex
  }

  // Cost matrix cost_mat[i * (m + 1) + j] for merging segments [i .. j)
  let stride = m + 1
  let cost_mat = Array::make(stride * stride, 0)
  let agg_ll = Array::make(286, 0)
  let agg_d = Array::make(30, 0)

  for i = 0; i < m; i = i + 1 {
    for k = 0; k < 286; k = k + 1 { agg_ll[k] = 0 }
    for k = 0; k < 30; k = k + 1 { agg_d[k] = 0 }
    let mut agg_ex = 0
    for j = i + 1; j <= m; j = j + 1 {
      let s_ll = seg_ll[j - 1]
      let s_d = seg_d[j - 1]
      for k = 0; k < 286; k = k + 1 { agg_ll[k] = agg_ll[k] + s_ll[k] }
      for k = 0; k < 30; k = k + 1 { agg_d[k] = agg_d[k] + s_d[k] }
      agg_ex = agg_ex + seg_extra[j - 1]
      cost_mat[i * stride + j] = estimate_block_bits(agg_ll, agg_d, agg_ex)
    }
  }

  let single_block_bits = cost_mat[0 * stride + m]

  // Dynamic programming over segment boundaries: dp[j] = min_{i < j} (dp[i] + cost(i, j))
  let dp = Array::make(m + 1, 1 << 30)
  let parent = Array::make(m + 1, 0)
  dp[0] = 0
  for j = 1; j <= m; j = j + 1 {
    for i = 0; i < j; i = i + 1 {
      let cand = dp[i] + cost_mat[i * stride + j]
      if cand < dp[j] {
        dp[j] = cand
        parent[j] = i
      }
    }
  }

  // Reconstruct cuts
  let rev_segs : Array[Int] = Array(capacity=m + 1)
  let mut cur = m
  while cur > 0 {
    rev_segs.push(pts[cur])
    cur = parent[cur]
  }
  rev_segs.push(0)
  let cuts : Array[Int] = Array(capacity=rev_segs.length())
  for i = rev_segs.length() - 1; i >= 0; i = i - 1 {
    cuts.push(rev_segs[i])
  }

  // Fine boundary refinement pass (local hill-climbing around each internal cut +/- 16 tokens)
  let mut refined_bits = dp[m]
  if cuts.length() > 2 {
    for ci = 1; ci < cuts.length() - 1; ci = ci + 1 {
      let prev_cut = cuts[ci - 1]
      let next_cut = cuts[ci + 1]
      let mut best_c = cuts[ci]
      let eval_pair = fn(mid : Int) -> Int {
        let ll1 = Array::make(286, 0)
        let d1 = Array::make(30, 0)
        let mut ex1 = 0
        for k = prev_cut; k < mid; k = k + 1 {
          let t = tokens[k]
          ll1[t.litlen] = ll1[t.litlen] + 1
          ex1 = ex1 + t.len_ebits
          if t.litlen >= 257 {
            d1[t.dist_sym] = d1[t.dist_sym] + 1
            ex1 = ex1 + t.dist_ebits
          }
        }
        let ll2 = Array::make(286, 0)
        let d2 = Array::make(30, 0)
        let mut ex2 = 0
        for k = mid; k < next_cut; k = k + 1 {
          let t = tokens[k]
          ll2[t.litlen] = ll2[t.litlen] + 1
          ex2 = ex2 + t.len_ebits
          if t.litlen >= 257 {
            d2[t.dist_sym] = d2[t.dist_sym] + 1
            ex2 = ex2 + t.dist_ebits
          }
        }
        estimate_block_bits(ll1, d1, ex1) + estimate_block_bits(ll2, d2, ex2)
      }
      let mut best_pair_cost = eval_pair(best_c)
      let lo = if best_c - 16 > prev_cut + 8 { best_c - 16 } else { prev_cut + 8 }
      let hi = if best_c + 16 < next_cut - 8 { best_c + 16 } else { next_cut - 8 }
      let mut probe = lo
      while probe <= hi {
        let c = eval_pair(probe)
        if c < best_pair_cost {
          best_pair_cost = c
          best_c = probe
        }
        probe = probe + 4
      }
      if best_c != cuts[ci] {
        let old_cost = eval_pair(cuts[ci])
        refined_bits = refined_bits - old_cost + best_pair_cost
        cuts[ci] = best_c
      }
    }
  }

  { cuts, total_bits: refined_bits, single_block_bits }
}
