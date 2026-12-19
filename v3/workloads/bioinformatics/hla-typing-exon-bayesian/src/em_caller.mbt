// ============================================================================
// Multi-Exon EM Abundance Estimator & Diploid Bayesian Genotype Caller
// ============================================================================

struct DiploidCall {
  locus_id : Int
  allele_u : Int
  allele_v : Int
  posterior_prob : Double
  em_log_likelihood : Double
  em_iters : Int
  g_group_ambiguities : Int
  top_allele_theta : Array[Double]
}

fn run_em_and_diploid_call(
  panel : HlaLocusPanel,
  rows : Array[ReadLikelihoodRow],
) -> DiploidCall {
  let n_alleles = panel.alleles.length()
  let n_reads = rows.length()

  // Convert normalized log-likelihoods into relative emission weights P(r_i | a)
  let lik_mat : Array[Array[Double]] = Array::new(capacity=n_reads)
  for r = 0; r < n_reads; r = r + 1 {
    let row = rows[r]
    let w : Array[Double] = Array::make(n_alleles, 0.0)
    for k = 0; k < row.compatible_alleles.length(); k = k + 1 {
      let a = row.compatible_alleles[k]
      w[a] = exp_f64(row.allele_logliks[a])
    }
    lik_mat.push(w)
  }

  // Initialize EM weights with blend of uniform + IMGT population prior
  let theta : Array[Double] = Array::make(n_alleles, 0.0)
  for a = 0; a < n_alleles; a = a + 1 {
    theta[a] = 0.5 / n_alleles.to_double() + 0.5 * panel.alleles[a].prior_freq
  }

  let mut last_ll = -1.0e18
  let mut iters_run = 0
  let dirichlet_alpha = 0.05

  for it = 0; it < 40; it = it + 1 {
    iters_run = it + 1
    let counts : Array[Double] = Array::make(n_alleles, dirichlet_alpha)
    let mut ll_sum = 0.0

    for r = 0; r < n_reads; r = r + 1 {
      let row = rows[r]
      let w = lik_mat[r]
      let mut denom = 0.0
      for k = 0; k < row.compatible_alleles.length(); k = k + 1 {
        let a = row.compatible_alleles[k]
        denom = denom + theta[a] * w[a]
      }
      if denom > 1.0e-30 {
        ll_sum = ll_sum + ln_f64(denom)
        let inv_d = 1.0 / denom
        for k = 0; k < row.compatible_alleles.length(); k = k + 1 {
          let a = row.compatible_alleles[k]
          counts[a] = counts[a] + theta[a] * w[a] * inv_d
        }
      }
    }

    let mut total_c = 0.0
    for a = 0; a < n_alleles; a = a + 1 {
      total_c = total_c + counts[a]
    }
    let inv_tc = if total_c > 0.0 { 1.0 / total_c } else { 1.0 }
    for a = 0; a < n_alleles; a = a + 1 {
      theta[a] = counts[a] * inv_tc
    }

    if it > 5 && (ll_sum - last_ll).abs() < 1.0e-7 {
      last_ll = ll_sum
      break
    }
    last_ll = ll_sum
  }

  // Select top candidate alleles for exact diploid Bayesian genotype scoring
  let cands : Array[Int] = Array::new(capacity=14)
  let used : Array[Bool] = Array::make(n_alleles, false)
  let top_k = if n_alleles < 12 { n_alleles } else { 12 }
  for _k = 0; _k < top_k; _k = _k + 1 {
    let mut best_a = -1
    let mut best_t = -1.0
    for a = 0; a < n_alleles; a = a + 1 {
      if not(used[a]) && theta[a] > best_t {
        best_t = theta[a]
        best_a = a
      }
    }
    if best_a >= 0 {
      used[best_a] = true
      cands.push(best_a)
    }
  }

  // Evaluate diploid log-posteriors log P(u, v | R) = log prior(u,v) + sum_r log(0.5*L[r,u] + 0.5*L[r,v])
  let pair_u : Array[Int] = Array::new(capacity=96)
  let pair_v : Array[Int] = Array::new(capacity=96)
  let pair_lp : Array[Double] = Array::new(capacity=96)
  let mut max_lp = -1.0e18

  for i = 0; i < cands.length(); i = i + 1 {
    let u = cands[i]
    for j = i; j < cands.length(); j = j + 1 {
      let v = cands[j]
      let pu = panel.alleles[u].prior_freq
      let pv = panel.alleles[v].prior_freq
      let het_factor = if u == v { 1.0 } else { 2.0 }
      let mut lp = ln_f64(het_factor * pu * pv)
      for r = 0; r < n_reads; r = r + 1 {
        let w = lik_mat[r]
        let mix_l = 0.5 * w[u] + 0.5 * w[v] + 1.0e-18
        lp = lp + ln_f64(mix_l)
      }
      pair_u.push(u)
      pair_v.push(v)
      pair_lp.push(lp)
      if lp > max_lp {
        max_lp = lp
      }
    }
  }

  // Log-sum-exp normalization
  let mut sum_exp = 0.0
  let mut best_idx = 0
  for p = 0; p < pair_lp.length(); p = p + 1 {
    let e = exp_f64(pair_lp[p] - max_lp)
    sum_exp = sum_exp + e
    if pair_lp[p] > pair_lp[best_idx] {
      best_idx = p
    }
  }
  let best_post = 1.0 / sum_exp

  // Count near-equivalent G-group genotype pairs within 1.5 log-likelihood units
  let mut ambig = 0
  for p = 0; p < pair_lp.length(); p = p + 1 {
    if max_lp - pair_lp[p] <= 1.5 {
      ambig = ambig + 1
    }
  }

  let cu = pair_u[best_idx]
  let cv = pair_v[best_idx]
  let (out_u, out_v) = if cu <= cv { (cu, cv) } else { (cv, cu) }

  {
    locus_id: panel.locus_id,
    allele_u: out_u,
    allele_v: out_v,
    posterior_prob: best_post,
    em_log_likelihood: last_ll,
    em_iters: iters_run,
    g_group_ambiguities: ambig,
    top_allele_theta: theta,
  }
}
