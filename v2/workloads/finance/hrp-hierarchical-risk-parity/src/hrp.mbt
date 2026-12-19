pub struct HrpResult {
  weights : FixedArray[Double]
  sort_ix : Array[Int]
  port_var : Double
  eq_var : Double
  ivp_var : Double
  minvar_var : Double
  div_ratio : Double
  max_merge_dist : Double
}

/// Inverse-Variance Portfolio (IVP) weights restricted to a subset of assets `items`
fn get_ivp_sub(cov : FixedArray[Double], n : Int, items : Array[Int]) -> Array[Double] {
  let m = items.length()
  let ivp : Array[Double] = []
  let mut inv_sum = 0.0
  for i = 0; i < m; i = i + 1 {
    let idx = items[i]
    let v = max_d(cov[idx * n + idx], 1.0e-12)
    let w = 1.0 / v
    ivp.push(w)
    inv_sum = inv_sum + w
  }
  for i = 0; i < m; i = i + 1 {
    ivp[i] = ivp[i] / inv_sum
  }
  ivp
}

/// Cluster variance V(C) = w_IVP^T * Sigma_{C,C} * w_IVP
fn get_cluster_var(cov : FixedArray[Double], n : Int, items : Array[Int]) -> Double {
  let w = get_ivp_sub(cov, n, items)
  let m = items.length()
  let mut var_c = 0.0
  for i = 0; i < m; i = i + 1 {
    let ii = items[i]
    let mut row = 0.0
    for j = 0; j < m; j = j + 1 {
      let jj = items[j]
      row = row + cov[ii * n + jj] * w[j]
    }
    var_c = var_c + w[i] * row
  }
  var_c
}

/// Recursive bisection (Lopez de Prado 2016 Algorithm Stage 3)
pub fn get_rec_bipart(
  cov : FixedArray[Double],
  n : Int,
  sort_ix : Array[Int],
) -> FixedArray[Double] {
  let w = FixedArray::make(n, 1.0)
  let queue : Array[Array[Int]] = [sort_ix]

  while queue.length() > 0 {
    let items = queue.pop().unwrap()
    let len = items.length()
    if len <= 1 {
      continue
    }
    let mid = len / 2
    let left : Array[Int] = []
    let right : Array[Int] = []
    for i = 0; i < mid; i = i + 1 {
      left.push(items[i])
    }
    for i = mid; i < len; i = i + 1 {
      right.push(items[i])
    }

    let c_var_0 = get_cluster_var(cov, n, left)
    let c_var_1 = get_cluster_var(cov, n, right)
    let denom = max_d(c_var_0 + c_var_1, 1.0e-18)
    let alpha = 1.0 - c_var_0 / denom

    for i = 0; i < left.length(); i = i + 1 {
      let idx = left[i]
      w[idx] = w[idx] * alpha
    }
    for i = 0; i < right.length(); i = i + 1 {
      let idx = right[i]
      w[idx] = w[idx] * (1.0 - alpha)
    }

    if left.length() > 1 {
      queue.push(left)
    }
    if right.length() > 1 {
      queue.push(right)
    }
  }
  w
}

/// Full HRP optimization pipeline + Markowitz / IVP / 1/N baselines
pub fn solve_hrp(
  cov : FixedArray[Double],
  corr : FixedArray[Double],
  n : Int,
  linkage : LinkageMethod,
) -> HrpResult {
  let dist_mat = build_hrp_distance_matrix(corr, n)
  let merges = hierarchical_cluster(dist_mat, n, linkage)
  let sort_ix = get_quasi_diag(merges, n)
  let w = get_rec_bipart(cov, n, sort_ix)

  let mut max_d_merge = 0.0
  for i = 0; i < merges.length(); i = i + 1 {
    if merges[i].dist > max_d_merge {
      max_d_merge = merges[i].dist
    }
  }

  let port_var = portfolio_variance(cov, w, n)

  // Equal-weight 1/N baseline
  let w_eq = FixedArray::make(n, 1.0 / n.to_double())
  let eq_var = portfolio_variance(cov, w_eq, n)

  // Global Inverse-Variance (IVP) baseline
  let all_items : Array[Int] = []
  for i = 0; i < n; i = i + 1 {
    all_items.push(i)
  }
  let ivp_arr = get_ivp_sub(cov, n, all_items)
  let w_ivp = FixedArray::make(n, 0.0)
  for i = 0; i < n; i = i + 1 {
    w_ivp[i] = ivp_arr[i]
  }
  let ivp_var = portfolio_variance(cov, w_ivp, n)

  // Unconstrained Markowitz Minimum-Variance: w_mv = Sigma^{-1} 1 / (1^T Sigma^{-1} 1)
  let ones = FixedArray::make(n, 1.0)
  let (ok, raw_mv) = solve_linear(cov, ones, n)
  let minvar_var = if ok {
    let mut sum_mv = 0.0
    for i = 0; i < n; i = i + 1 {
      sum_mv = sum_mv + raw_mv[i]
    }
    if abs_d(sum_mv) > 1.0e-12 {
      let w_mv = FixedArray::make(n, 0.0)
      for i = 0; i < n; i = i + 1 {
        w_mv[i] = raw_mv[i] / sum_mv
      }
      portfolio_variance(cov, w_mv, n)
    } else {
      port_var
    }
  } else {
    port_var
  }

  // Diversification ratio = (sum w_i * sigma_i) / sqrt(w^T Sigma w)
  let mut w_sig = 0.0
  for i = 0; i < n; i = i + 1 {
    w_sig = w_sig + w[i] * max_d(cov[i * n + i], 1.0e-12).sqrt()
  }
  let div_ratio = w_sig / max_d(port_var, 1.0e-18).sqrt()

  {
    weights: w,
    sort_ix,
    port_var,
    eq_var,
    ivp_var,
    minvar_var,
    div_ratio,
    max_merge_dist: max_d_merge,
  }
}

pub struct BacktestStats {
  sharpe_hrp : Double
  sharpe_eq : Double
  max_dd_hrp : Double
  turnover_hrp : Double
}

/// Out-of-sample rolling rebalance walk-forward backtest comparing HRP vs 1/N
pub fn backtest_hrp(
  ret : FixedArray[Double],
  t_days : Int,
  n : Int,
  train_win : Int,
  rebal_step : Int,
) -> BacktestStats {
  let mut cur_w = FixedArray::make(n, 1.0 / n.to_double())
  let mut nav_hrp = 1.0
  let mut peak_hrp = 1.0
  let mut max_dd = 0.0
  let mut sum_r_hrp = 0.0
  let mut sum_r2_hrp = 0.0
  let mut sum_r_eq = 0.0
  let mut sum_r2_eq = 0.0
  let mut oos_days = 0
  let mut turnover = 0.0

  for t = train_win; t < t_days; t = t + 1 {
    if (t - train_win) % rebal_step == 0 {
      let (cov, corr) = estimate_ledoit_wolf_cov(ret, t - train_win, train_win, n, 0.15)
      let res = solve_hrp(cov, corr, n, Single)
      for i = 0; i < n; i = i + 1 {
        turnover = turnover + abs_d(res.weights[i] - cur_w[i])
      }
      cur_w = res.weights
    }

    let mut r_hrp = 0.0
    let mut r_eq = 0.0
    let row = t * n
    let inv_n = 1.0 / n.to_double()
    for i = 0; i < n; i = i + 1 {
      r_hrp = r_hrp + cur_w[i] * ret[row + i]
      r_eq = r_eq + inv_n * ret[row + i]
    }

    nav_hrp = nav_hrp * (1.0 + r_hrp)
    if nav_hrp > peak_hrp {
      peak_hrp = nav_hrp
    }
    let dd = (peak_hrp - nav_hrp) / peak_hrp
    if dd > max_dd {
      max_dd = dd
    }

    sum_r_hrp = sum_r_hrp + r_hrp
    sum_r2_hrp = sum_r2_hrp + r_hrp * r_hrp
    sum_r_eq = sum_r_eq + r_eq
    sum_r2_eq = sum_r2_eq + r_eq * r_eq
    oos_days = oos_days + 1
  }

  let d_f = max_d(oos_days.to_double(), 1.0)
  let m_hrp = sum_r_hrp / d_f
  let v_hrp = max_d(sum_r2_hrp / d_f - m_hrp * m_hrp, 1.0e-12)
  let m_eq = sum_r_eq / d_f
  let v_eq = max_d(sum_r2_eq / d_f - m_eq * m_eq, 1.0e-12)

  let ann = (252.0).sqrt()
  {
    sharpe_hrp: (m_hrp / v_hrp.sqrt()) * ann,
    sharpe_eq: (m_eq / v_eq.sqrt()) * ann,
    max_dd_hrp: max_dd,
    turnover_hrp: turnover,
  }
}
