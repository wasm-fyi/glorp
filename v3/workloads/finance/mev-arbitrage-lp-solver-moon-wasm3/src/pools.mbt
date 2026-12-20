fn fabs_d(x : Double) -> Double {
  if x < 0.0 { -x } else { x }
}

pub fn cpmm_quote(dx : Double, r_in : Double, r_out : Double, fee_bps : Double) -> Double {
  if dx <= 0.0 || r_in <= 0.0 || r_out <= 0.0 {
    return 0.0
  }
  let fee_mult = 1.0 - fee_bps * 1.0e-4
  let dx_eff = dx * fee_mult
  (r_out * dx_eff) / (r_in + dx_eff)
}

pub fn stableswap_get_d(reserves : Array[Double], n_coins : Int, amp : Double) -> Double {
  let mut sum = 0.0
  for i = 0; i < n_coins; i = i + 1 {
    sum += reserves[i]
  }
  if sum <= 0.0 {
    return 0.0
  }
  let n_f = n_coins.to_double()
  let ann = amp * n_f
  let mut d = sum
  for _iter = 0; _iter < 64; _iter = _iter + 1 {
    let mut d_p = d
    for i = 0; i < n_coins; i = i + 1 {
      let denom = reserves[i] * n_f
      if denom <= 1.0e-12 {
        return d
      }
      d_p = d_p * d / denom
    }
    let d_prev = d
    let num = (ann * sum + d_p * n_f) * d
    let den = (ann - 1.0) * d + (n_f + 1.0) * d_p
    d = num / den
    if fabs_d(d - d_prev) <= 1.0e-9 * (1.0 + d) {
      break
    }
  }
  d
}

pub fn stableswap_get_y(
  reserves : Array[Double],
  n_coins : Int,
  amp : Double,
  i_idx : Int,
  j_idx : Int,
  x_new : Double
) -> Double {
  let d = stableswap_get_d(reserves, n_coins, amp)
  let n_f = n_coins.to_double()
  let ann = amp * n_f
  let mut c = d
  let mut s = 0.0
  for k = 0; k < n_coins; k = k + 1 {
    if k != j_idx {
      let xk = if k == i_idx { x_new } else { reserves[k] }
      s += xk
      c = c * d / (xk * n_f)
    }
  }
  c = c * d / (ann * n_f)
  let b = s + d / ann
  let mut y = d
  for _iter = 0; _iter < 64; _iter = _iter + 1 {
    let y_prev = y
    y = (y * y + c) / (2.0 * y + b - d)
    if fabs_d(y - y_prev) <= 1.0e-9 * (1.0 + y) {
      break
    }
  }
  y
}

pub fn stableswap_quote(
  pool : Pool,
  in_coin : Int,
  out_coin : Int,
  dx : Double
) -> Double {
  if dx <= 0.0 || in_coin == out_coin {
    return 0.0
  }
  let x_new = pool.reserves[in_coin] + dx
  let y_new = stableswap_get_y(pool.reserves, pool.n_coins, pool.amp, in_coin, out_coin, x_new)
  let dy_gross = pool.reserves[out_coin] - y_new
  if dy_gross <= 0.0 {
    return 0.0
  }
  dy_gross * (1.0 - pool.fee_bps * 1.0e-4)
}

// Piecewise 3-band Uniswap V3 concentrated liquidity swap:
// Active tick range [sqrt_p / tick_band, sqrt_p * tick_band] has liquidity L_active,
// outer tick wings have liquidity L_outer.
pub fn v3_quote_and_next_sqrt(
  pool : Pool,
  zero_for_one : Bool,
  dx : Double
) -> (Double, Double) {
  if dx <= 0.0 {
    return (0.0, pool.sqrt_p)
  }
  let fee_mult = 1.0 - pool.fee_bps * 1.0e-4
  let mut rem_in = dx * fee_mult
  let mut sp = pool.sqrt_p
  let sp_lo = sp / pool.tick_band
  let sp_hi = sp * pool.tick_band
  let mut total_out = 0.0

  if zero_for_one {
    // Selling token0 pushes sqrt_p DOWN (1/sp increases)
    // Max token0 in active band: L_act * (1/sp_lo - 1/sp)
    let max_dx0_act = pool.liq_active * (1.0 / sp_lo - 1.0 / sp)
    if rem_in <= max_dx0_act {
      let inv_sp_new = 1.0 / sp + rem_in / pool.liq_active
      let sp_new = 1.0 / inv_sp_new
      total_out += pool.liq_active * (sp - sp_new)
      sp = sp_new
    } else {
      total_out += pool.liq_active * (sp - sp_lo)
      rem_in -= max_dx0_act
      sp = sp_lo
      let inv_sp_new = 1.0 / sp + rem_in / pool.liq_outer
      let sp_new = 1.0 / inv_sp_new
      total_out += pool.liq_outer * (sp - sp_new)
      sp = sp_new
    }
  } else {
    // Selling token1 pushes sqrt_p UP
    let max_dx1_act = pool.liq_active * (sp_hi - sp)
    if rem_in <= max_dx1_act {
      let sp_new = sp + rem_in / pool.liq_active
      total_out += pool.liq_active * (1.0 / sp - 1.0 / sp_new)
      sp = sp_new
    } else {
      total_out += pool.liq_active * (1.0 / sp - 1.0 / sp_hi)
      rem_in -= max_dx1_act
      sp = sp_hi
      let sp_new = sp + rem_in / pool.liq_outer
      total_out += pool.liq_outer * (1.0 / sp - 1.0 / sp_new)
      sp = sp_new
    }
  }
  (total_out, sp)
}

pub fn pool_quote_out(pool : Pool, in_coin : Int, out_coin : Int, dx : Double) -> Double {
  if dx <= 0.0 || in_coin == out_coin {
    return 0.0
  }
  match pool.kind {
    Cpmm => cpmm_quote(dx, pool.reserves[in_coin], pool.reserves[out_coin], pool.fee_bps)
    StableSwap => stableswap_quote(pool, in_coin, out_coin, dx)
    ConcentratedV3 => {
      let (out, _sp) = v3_quote_and_next_sqrt(pool, in_coin == 0, dx)
      let cap = pool.reserves[out_coin] * 0.98
      if out > cap { cap } else { out }
    }
  }
}

pub fn pool_execute_swap(pool : Pool, in_coin : Int, out_coin : Int, dx : Double) -> Double {
  if dx <= 0.0 || in_coin == out_coin {
    return 0.0
  }
  let dy = pool_quote_out(pool, in_coin, out_coin, dx)
  if dy <= 0.0 {
    return 0.0
  }
  match pool.kind {
    Cpmm | StableSwap => {
      pool.reserves[in_coin] = pool.reserves[in_coin] + dx
      pool.reserves[out_coin] = pool.reserves[out_coin] - dy
    }
    ConcentratedV3 => {
      let (out, sp_new) = v3_quote_and_next_sqrt(pool, in_coin == 0, dx)
      let actual_out = if out > pool.reserves[out_coin] * 0.98 {
        pool.reserves[out_coin] * 0.98
      } else {
        out
      }
      pool.reserves[in_coin] = pool.reserves[in_coin] + dx
      pool.reserves[out_coin] = pool.reserves[out_coin] - actual_out
      pool.sqrt_p = sp_new
      return actual_out
    }
  }
  dy
}

pub fn pool_spot_rate(pool : Pool, in_coin : Int, out_coin : Int) -> Double {
  // Finite-difference derivative at tiny probe 1e-4 * reserve[in_coin]
  let probe = pool.reserves[in_coin] * 1.0e-5
  if probe <= 1.0e-9 {
    return 0.0
  }
  pool_quote_out(pool, in_coin, out_coin, probe) / probe
}

pub fn eval_cycle_output(
  pools : Array[Pool],
  edges : Array[SwapEdge],
  cycle : ArbCycle,
  dx : Double
) -> Double {
  if dx <= 0.0 {
    return 0.0
  }
  let mut amt = dx
  let n_hops = cycle.edge_indices.length()
  for h = 0; h < n_hops; h = h + 1 {
    let e = edges[cycle.edge_indices[h]]
    amt = pool_quote_out(pools[e.pool_idx], e.in_coin, e.out_coin, amt)
    if amt <= 0.0 {
      return 0.0
    }
  }
  amt
}

pub fn execute_cycle(
  pools : Array[Pool],
  edges : Array[SwapEdge],
  cycle : ArbCycle,
  dx : Double
) -> Double {
  if dx <= 0.0 {
    return 0.0
  }
  let mut amt = dx
  let n_hops = cycle.edge_indices.length()
  for h = 0; h < n_hops; h = h + 1 {
    let e = edges[cycle.edge_indices[h]]
    amt = pool_execute_swap(pools[e.pool_idx], e.in_coin, e.out_coin, amt)
    if amt <= 0.0 {
      return 0.0
    }
  }
  amt
}
