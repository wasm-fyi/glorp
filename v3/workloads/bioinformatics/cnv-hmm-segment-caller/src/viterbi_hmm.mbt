///|
/// 6-state CNV emission HMM (HomDel, HetDel, Neutral, CN-LOH, Gain, Amp) + Viterbi decoder.
pub struct CnvStateParams {
  id : Int
  mu_log2 : Double
  sigma_log2 : Double
  baf_modes : FixedArray[Double]
  sigma_baf : Double
  prior : Double
}

///|
pub struct CnvSegment {
  chrom : Int
  start_bin : Int
  end_bin : Int
  state : Int
  mean_log2 : Double
  mean_dev_baf : Double
  llr_score : Double
}

///|
pub struct CnvHmmModel {
  states : FixedArray[CnvStateParams]
  log_trans : FixedArray[Double] // 6 x 6 row-major
}

///|
pub fn CnvHmmModel::new() -> CnvHmmModel {
  let states : FixedArray[CnvStateParams] = [
    { id: 0, mu_log2: -2.55, sigma_log2: 0.55, baf_modes: [0.50], sigma_baf: 0.18, prior: 0.03 },
    { id: 1, mu_log2: -0.95, sigma_log2: 0.24, baf_modes: [0.06, 0.94], sigma_baf: 0.075, prior: 0.10 },
    { id: 2, mu_log2: 0.0, sigma_log2: 0.19, baf_modes: [0.04, 0.50, 0.96], sigma_baf: 0.065, prior: 0.65 },
    { id: 3, mu_log2: 0.0, sigma_log2: 0.21, baf_modes: [0.05, 0.95], sigma_baf: 0.065, prior: 0.06 },
    { id: 4, mu_log2: 0.585, sigma_log2: 0.22, baf_modes: [0.04, 0.333, 0.667, 0.96], sigma_baf: 0.070, prior: 0.11 },
    { id: 5, mu_log2: 1.32, sigma_log2: 0.34, baf_modes: [0.04, 0.22, 0.50, 0.78, 0.96], sigma_baf: 0.080, prior: 0.05 },
  ]
  let n_s = 6
  let log_trans = FixedArray::make(n_s * n_s, 0.0)
  for i = 0; i < n_s; i = i + 1 {
    let stay = if i == 2 { 0.985 } else { 0.965 }
    let leave = (1.0 - stay) / (n_s - 1).to_double()
    for j = 0; j < n_s; j = j + 1 {
      let p = if i == j { stay } else { leave }
      log_trans[i * n_s + j] = @math.ln(p)
    }
  }
  { states, log_trans }
}

///|
fn log_gauss(x : Double, mu : Double, sigma : Double) -> Double {
  let z = (x - mu) / sigma
  -0.5 * z * z - @math.ln(sigma * 2.5066282746310002)
}

///|
fn log_sum_exp(arr : FixedArray[Double], len : Int) -> Double {
  let mut max_v = arr[0]
  for i = 1; i < len; i = i + 1 {
    if arr[i] > max_v {
      max_v = arr[i]
    }
  }
  let mut sum_e = 0.0
  for i = 0; i < len; i = i + 1 {
    sum_e = sum_e + @math.exp(arr[i] - max_v)
  }
  max_v + @math.ln(sum_e)
}

///|
pub fn CnvHmmModel::emission_log_prob(
  self : CnvHmmModel,
  state_idx : Int,
  log2_r : Double,
  baf : Double,
) -> Double {
  let st = self.states[state_idx]
  let lp_depth = log_gauss(log2_r, st.mu_log2, st.sigma_log2)
  let m_count = st.baf_modes.length()
  let comp_lp = FixedArray::make(5, -1.0e9)
  let log_mix = -@math.ln(m_count.to_double())
  for m = 0; m < m_count; m = m + 1 {
    comp_lp[m] = log_mix + log_gauss(baf, st.baf_modes[m], st.sigma_baf)
  }
  let lp_baf = log_sum_exp(comp_lp, m_count)
  lp_depth + lp_baf
}

///|
pub fn CnvHmmModel::decode_viterbi(
  self : CnvHmmModel,
  chroms : FixedArray[Int],
  log2_corr : FixedArray[Double],
  bafs : FixedArray[Double],
) -> (FixedArray[Int], Array[CnvSegment], Double) {
  let n = log2_corr.length()
  let n_s = 6
  let dp_prev = FixedArray::make(n_s, 0.0)
  let dp_curr = FixedArray::make(n_s, 0.0)
  let backptr = FixedArray::make(n * n_s, 0)
  let path = FixedArray::make(n, 2)

  // Initialize bin 0
  for s = 0; s < n_s; s = s + 1 {
    dp_prev[s] = @math.ln(self.states[s].prior) +
      self.emission_log_prob(s, log2_corr[0], bafs[0])
    backptr[s] = s
  }

  for t = 1; t < n; t = t + 1 {
    let same_chr = chroms[t] == chroms[t - 1]
    for s = 0; s < n_s; s = s + 1 {
      let emit = self.emission_log_prob(s, log2_corr[t], bafs[t])
      if !same_chr {
        dp_curr[s] = @math.ln(self.states[s].prior) + emit
        backptr[t * n_s + s] = s
      } else {
        let mut best_prev = 0
        let mut best_val = dp_prev[0] + self.log_trans[0 * n_s + s]
        for p = 1; p < n_s; p = p + 1 {
          let cand = dp_prev[p] + self.log_trans[p * n_s + s]
          if cand > best_val {
            best_val = cand
            best_prev = p
          }
        }
        dp_curr[s] = best_val + emit
        backptr[t * n_s + s] = best_prev
      }
    }
    for s = 0; s < n_s; s = s + 1 {
      dp_prev[s] = dp_curr[s]
    }
  }

  // Backtrack from best final state
  let mut best_last = 0
  let mut best_total_lp = dp_prev[0]
  for s = 1; s < n_s; s = s + 1 {
    if dp_prev[s] > best_total_lp {
      best_total_lp = dp_prev[s]
      best_last = s
    }
  }
  path[n - 1] = best_last
  for t = n - 1; t >= 1; t = t - 1 {
    if chroms[t] == chroms[t - 1] {
      path[t - 1] = backptr[t * n_s + path[t]]
    } else {
      // Find best end-of-previous-chromosome state? We reset across chr boundary; keep local argmax
      let mut best_chr_end = 2
      let mut best_e = -1.0e18
      for s = 0; s < n_s; s = s + 1 {
        let e = self.emission_log_prob(s, log2_corr[t - 1], bafs[t - 1])
        if e > best_e {
          best_e = e
          best_chr_end = s
        }
      }
      path[t - 1] = best_chr_end
    }
  }

  // Merge consecutive runs into CNV segments
  let segments : Array[CnvSegment] = []
  let mut seg_start = 0
  while seg_start < n {
    let st = path[seg_start]
    let chr = chroms[seg_start]
    let mut seg_end = seg_start
    let mut sum_l2 = 0.0
    let mut sum_dev_baf = 0.0
    let mut llr = 0.0
    while seg_end < n && chroms[seg_end] == chr && path[seg_end] == st {
      sum_l2 = sum_l2 + log2_corr[seg_end]
      let dev = bafs[seg_end] - 0.5
      sum_dev_baf = sum_dev_baf + (if dev < 0.0 { -dev } else { dev })
      let lp_st = self.emission_log_prob(st, log2_corr[seg_end], bafs[seg_end])
      let lp_neut = self.emission_log_prob(2, log2_corr[seg_end], bafs[seg_end])
      llr = llr + (lp_st - lp_neut)
      seg_end = seg_end + 1
    }
    let len = (seg_end - seg_start).to_double()
    segments.push({
      chrom: chr,
      start_bin: seg_start,
      end_bin: seg_end - 1,
      state: st,
      mean_log2: sum_l2 / len,
      mean_dev_baf: sum_dev_baf / len,
      llr_score: llr,
    })
    seg_start = seg_end
  }

  (path, segments, best_total_lp)
}
