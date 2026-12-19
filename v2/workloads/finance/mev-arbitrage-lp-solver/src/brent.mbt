fn abs_d(x : Double) -> Double {
  if x < 0.0 { -x } else { x }
}

// Brent's 1D minimization on f(x) = -net_profit(x) over [ax, bx]
pub fn brent_maximize_profit(
  pools : Array[Pool],
  edges : Array[SwapEdge],
  cycle : ArbCycle,
  dx_lo : Double,
  dx_hi : Double,
  gas_cost : Double
) -> BrentResult {
  let phi = 0.3819660112501051 // (3 - sqrt(5)) / 2
  let mut a = dx_lo
  let mut b = dx_hi
  let mut x = a + phi * (b - a)
  let mut w = x
  let mut v = x

  let eval_neg = fn(dx : Double) -> Double {
    let out = eval_cycle_output(pools, edges, cycle, dx)
    -(out - dx - gas_cost)
  }

  let mut fx = eval_neg(x)
  let mut fw = fx
  let mut fv = fx
  let mut d = 0.0
  let mut e = 0.0
  let mut iters = 0

  for iter = 0; iter < 55; iter = iter + 1 {
    iters = iter + 1
    let m = 0.5 * (a + b)
    let tol = 1.0e-7 * abs_d(x) + 1.0e-8
    let tol2 = 2.0 * tol
    if abs_d(x - m) <= tol2 - 0.5 * (b - a) {
      break
    }

    let mut use_golden = true
    let mut u = 0.0
    if abs_d(e) > tol {
      let r = (x - w) * (fx - fv)
      let mut q = (x - v) * (fx - fw)
      let mut p = (x - v) * q - (x - w) * r
      q = 2.0 * (q - r)
      if q > 0.0 {
        p = -p
      } else {
        q = -q
      }
      let etemp = e
      e = d
      if abs_d(p) < abs_d(0.5 * q * etemp) && p > q * (a - x) && p < q * (b - x) {
        d = p / q
        u = x + d
        if (u - a) < tol2 || (b - u) < tol2 {
          d = if x < m { tol } else { -tol }
        }
        use_golden = false
      }
    }
    if use_golden {
      e = if x < m { b - x } else { a - x }
      d = phi * e
    }

    u = if abs_d(d) >= tol {
      x + d
    } else if d > 0.0 {
      x + tol
    } else {
      x - tol
    }
    let fu = eval_neg(u)

    if fu <= fx {
      if u < x { b = x } else { a = x }
      v = w; fv = fw
      w = x; fw = fx
      x = u; fx = fu
    } else {
      if u < x { a = u } else { b = u }
      if fu <= fw || w == x {
        v = w; fv = fw
        w = u; fw = fu
      } else if fu <= fv || v == x || v == w {
        v = u; fv = fu
      }
    }
  }

  let gross = eval_cycle_output(pools, edges, cycle, x)
  let net = gross - x - gas_cost
  { opt_dx: x, gross_out: gross, net_profit: net, iters }
}

pub fn solve_block_mev(
  pools : Array[Pool],
  num_tokens : Int,
  anchors : Array[Int],
  gas_by_token : Array[Double],
  buf : @buffer.Buffer
) -> BlockSummary {
  let edges = build_edges(pools)
  let spfa_neg = count_spfa_negative_cycles(num_tokens, edges)
  let candidates = enumerate_profitable_cycles(num_tokens, pools.length(), edges, anchors, 4)

  let mut executed = 0
  let mut tot_profit = 0.0
  let mut tot_vol = 0.0

  // Execute top profitable cycles sequentially, re-evaluating against live updated reserves!
  let limit = if candidates.length() < 16 { candidates.length() } else { 16 }
  for idx = 0; idx < limit; idx = idx + 1 {
    let c = candidates[idx]
    // Recompute current edges on mutated pools so stale cycles aren't executed at a loss
    let live_edges = build_edges(pools)
    let mut live_gain = 1.0
    let mut valid_cycle = true
    let live_edge_idx : Array[Int] = []

    for h = 0; h < c.edge_indices.length(); h = h + 1 {
      let old_e = edges[c.edge_indices[h]]
      let mut matched = -1
      for j = 0; j < live_edges.length(); j = j + 1 {
        let le = live_edges[j]
        if le.pool_idx == old_e.pool_idx && le.in_coin == old_e.in_coin && le.out_coin == old_e.out_coin {
          matched = j
          break
        }
      }
      if matched < 0 {
        valid_cycle = false
        break
      }
      live_edge_idx.push(matched)
      live_gain *= live_edges[matched].spot_rate
    }

    if !valid_cycle || live_gain <= 1.0005 {
      continue
    }

    let live_c : ArbCycle = {
      start_tok: c.start_tok,
      edge_indices: live_edge_idx,
      spot_gain: live_gain,
    }
    let first_e = live_edges[live_c.edge_indices[0]]
    let max_dx = pools[first_e.pool_idx].reserves[first_e.in_coin] * 0.45
    let min_dx = max_dx * 1.0e-5
    if max_dx <= min_dx {
      continue
    }
    let gas = gas_by_token[c.start_tok]
    let opt = brent_maximize_profit(pools, live_edges, live_c, min_dx, max_dx, gas)

    if opt.net_profit > 0.0 {
      let out = execute_cycle(pools, live_edges, live_c, opt.opt_dx)
      let realized_net = out - opt.opt_dx - gas
      if realized_net > 0.0 {
        executed += 1
        tot_profit += realized_net * gas_by_token[c.start_tok] / gas
        // Normalize profit into USD proxy using gas_by_token relative scale
        let usd_scale = 20.0 / gas
        tot_profit -= realized_net
        tot_profit += realized_net * usd_scale
        tot_vol += opt.opt_dx * usd_scale

        buf.write_int_le(c.start_tok)
        buf.write_int_le(c.edge_indices.length())
        buf.write_double_le(opt.opt_dx)
        buf.write_double_le(realized_net)
        buf.write_int_le(opt.iters)
      }
    }
  }

  {
    spfa_neg_cycles: spfa_neg,
    candidate_cycles: candidates.length(),
    executed_arbs: executed,
    total_profit: tot_profit,
    total_volume: tot_vol,
  }
}
