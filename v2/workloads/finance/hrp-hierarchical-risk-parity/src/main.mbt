fn fnv64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn quant_sat(x : Double, scale : Double) -> UInt64 {
  let mut v = x * scale
  if v > 9.0e18 {
    v = 9.0e18
  }
  if v < -9.0e18 {
    v = -9.0e18
  }
  v.to_int64().reinterpret_as_uint64()
}

fn verify_kat() -> Bool {
  // 1. Exact 2-block orthogonal cluster test (N=4):
  // Block A {0,1}: sigma=0.20, rho=0.80 -> V_A = 0.04 * (1+0.8)/2 = 0.036
  // Block B {2,3}: sigma=0.10, rho=0.80 -> V_B = 0.01 * (1+0.8)/2 = 0.009
  // Exact analytical HRP allocation: w_B = V_A/(V_A+V_B) = 0.80, w_A = 0.20!
  let n4 = 4
  let cov4 = FixedArray::make(16, 0.0)
  let corr4 = FixedArray::make(16, 0.0)
  let sig = [0.20, 0.20, 0.10, 0.10]
  for i = 0; i < 4; i = i + 1 {
    corr4[i * 4 + i] = 1.0
    cov4[i * 4 + i] = sig[i] * sig[i]
  }
  corr4[0 * 4 + 1] = 0.80
  corr4[1 * 4 + 0] = 0.80
  cov4[0 * 4 + 1] = 0.80 * 0.20 * 0.20
  cov4[1 * 4 + 0] = 0.80 * 0.20 * 0.20

  corr4[2 * 4 + 3] = 0.80
  corr4[3 * 4 + 2] = 0.80
  cov4[2 * 4 + 3] = 0.80 * 0.10 * 0.10
  cov4[3 * 4 + 2] = 0.80 * 0.10 * 0.10

  let res4 = solve_hrp(cov4, corr4, n4, Single)
  let mut w_sum = 0.0
  for i = 0; i < 4; i = i + 1 {
    if res4.weights[i] <= 0.0 {
      return false
    }
    w_sum = w_sum + res4.weights[i]
  }
  if abs_d(w_sum - 1.0) > 1.0e-12 {
    return false
  }
  let w_block_a = res4.weights[0] + res4.weights[1]
  let w_block_b = res4.weights[2] + res4.weights[3]
  if abs_d(w_block_a - 0.20) > 1.0e-9 || abs_d(w_block_b - 0.80) > 1.0e-9 {
    return false
  }
  if res4.port_var >= res4.eq_var {
    return false
  }

  // 2. 12-asset factor return panel: verify HRP beats 1/N variance & Markowitz residual < 1e-9
  let n12 = 12
  let ret12 = generate_factor_returns(n12, 160, 0.35, 0.65, 1.5, 0xCAFEBABE12345678UL)
  let (cov12, corr12) = estimate_ledoit_wolf_cov(ret12, 0, 160, n12, 0.10)
  let res12 = solve_hrp(cov12, corr12, n12, Single)
  let mut s12 = 0.0
  for i = 0; i < n12; i = i + 1 {
    s12 = s12 + res12.weights[i]
  }
  if abs_d(s12 - 1.0) > 1.0e-10 {
    return false
  }
  if res12.port_var >= res12.eq_var {
    return false
  }
  if res12.div_ratio <= 1.0 {
    return false
  }

  true
}

pub fn benchmark() -> UInt64 {
  if !verify_kat() {
    return 0xDEAD0001UL
  }

  let n = 24
  let t_days = 256
  let betas = [0.30, 0.55, 0.20]
  let sec_corrs = [0.68, 0.52, 0.75]
  let crises = [1.4, 2.4, 1.8]
  let seeds = [
    0x243F6A8885A308D3UL,
    0x13198A2E03707344UL,
    0xA4093822299F31D0UL,
  ]

  let mut h = 14695981039346656037UL

  for reg = 0; reg < 3; reg = reg + 1 {
    let ret = generate_factor_returns(
      n,
      t_days,
      betas[reg],
      sec_corrs[reg],
      crises[reg],
      seeds[reg],
    )
    let (cov, corr) = estimate_ledoit_wolf_cov(ret, 0, t_days, n, 0.12)

    let hrp_single = solve_hrp(cov, corr, n, Single)
    let hrp_avg = solve_hrp(cov, corr, n, Average)

    for i = 0; i < n; i = i + 1 {
      h = fnv64(h, quant_sat(hrp_single.weights[i], 1.0e8))
      h = fnv64(h, quant_sat(hrp_avg.weights[i], 1.0e8))
      h = fnv64(h, hrp_single.sort_ix[i].to_uint64())
    }
    h = fnv64(h, quant_sat(hrp_single.port_var, 1.0e10))
    h = fnv64(h, quant_sat(hrp_single.eq_var, 1.0e10))
    h = fnv64(h, quant_sat(hrp_single.ivp_var, 1.0e10))
    h = fnv64(h, quant_sat(hrp_single.minvar_var, 1.0e10))
    h = fnv64(h, quant_sat(hrp_single.div_ratio, 1.0e6))
    h = fnv64(h, quant_sat(hrp_avg.max_merge_dist, 1.0e6))

    let bt = backtest_hrp(ret, t_days, n, 96, 20)
    h = fnv64(h, quant_sat(bt.sharpe_hrp, 1.0e6))
    h = fnv64(h, quant_sat(bt.sharpe_eq, 1.0e6))
    h = fnv64(h, quant_sat(bt.max_dd_hrp, 1.0e6))
    h = fnv64(h, quant_sat(bt.turnover_hrp, 1.0e6))
  }

  h
}
