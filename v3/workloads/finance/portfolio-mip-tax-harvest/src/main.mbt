// ============================================================================
// Quarterly Rebalance Orchestrator & WasmGC Checksum Entrypoint
// ============================================================================

fn apply_rebalance_trades(
  day : Int,
  secs : Array[Security],
  forest : Array[Array[TaxLot]],
  ledger : WashSaleLedger,
  w_target : Array[Double],
  total_cash_and_nav : Double,
  next_lot_id : Ref[Int]
) -> Double {
  let n = secs.length()
  let (w_cur, cur_nav) = compute_weights_from_forest(secs, forest)
  let nav = if total_cash_and_nav > cur_nav { total_cash_and_nav } else { cur_nav }
  let mut turnover_dollars = 0.0

  for i = 0; i < n; i = i + 1 {
    let sec = secs[i]
    let target_val = w_target[i] * nav
    let cur_val = w_cur[i] * cur_nav
    let diff = target_val - cur_val
    if diff > 25.0 {
      // Buy replacement / underweighted security -> creates new Taxable tax lot
      let sh = diff / sec.price
      let new_lot : TaxLot = {
        lot_id: next_lot_id.val,
        sec_id: i,
        account: AccountKind::Taxable,
        shares: sh,
        cost_basis_per_share: sec.price,
        acq_day: day,
        is_drip: false,
        wash_adjusted: false,
      }
      next_lot_id.val = next_lot_id.val + 1
      forest[i].push(new_lot)
      ledger.record_buy(day, sec, AccountKind::Taxable, sh)
      turnover_dollars = turnover_dollars + diff
    } else if diff < -25.0 {
      // Trim overweight security HIFO (highest cost basis first to minimize realized gain)
      let mut sh_to_sell = (-diff) / sec.price
      let lots = forest[i]
      // Sort lots by descending cost_basis_per_share
      for a = 1; a < lots.length(); a = a + 1 {
        let key = lots[a]
        let mut b = a - 1
        while b >= 0 && lots[b].cost_basis_per_share < key.cost_basis_per_share {
          lots[b + 1] = lots[b]
          b = b - 1
        }
        lots[b + 1] = key
      }
      for k = 0; k < lots.length(); k = k + 1 {
        if sh_to_sell <= 1.0e-6 {
          break
        }
        let lot = lots[k]
        if lot.account != AccountKind::Taxable {
          continue
        }
        let sold = if lot.shares < sh_to_sell { lot.shares } else { sh_to_sell }
        lot.shares = lot.shares - sold
        sh_to_sell = sh_to_sell - sold
        turnover_dollars = turnover_dollars + sold * sec.price
      }
    }
  }
  if nav > 0.0 { turnover_dollars / nav } else { 0.0 }
}

fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  let mut z = h ^ v
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

pub fn benchmark() -> UInt64 {
  let rng : Ref[UInt64] = { val: 0x20261218A7F91235UL }
  let cfg = default_config()
  let initial_nav = 4500000.0

  let secs = build_securities(rng)
  let cov = build_covariance(secs)
  let (forest, init_buys, next_lot_id) = build_initial_lots(secs, initial_nav, rng)
  let ledger = WashSaleLedger::new(init_buys)

  let w_bench : Array[Double] = Array::make(secs.length(), 0.0)
  for i = 0; i < secs.length(); i = i + 1 {
    w_bench[i] = secs[i].bench_weight
  }

  let report = @buffer.new(size_hint=256)
  let mut checksum : UInt64 = 0x7461786861727633UL // "taxharv3"

  for q = 0; q < 4; q = q + 1 {
    let day = q * 91
    step_market_prices(secs, rng, q)

    // Periodic IRA dividend reinvestment event triggering cross-account wash awareness
    if q % 2 == 1 {
      let ira_sec = secs[(q * 7 + 3) % secs.length()]
      ledger.record_buy(day - 6, ira_sec, AccountKind::TraditionalIRA, 42.0)
    }

    let (_, nav_pre) = compute_weights_from_forest(secs, forest)
    let max_harvest_dollars = nav_pre * 0.22
    let (decisions, st_loss, lt_loss, disallowed, tax_alpha) = harvest_tax_losses(
      day,
      secs,
      forest,
      ledger,
      cfg,
      max_harvest_dollars,
    )

    let (w_post, _) = compute_weights_from_forest(secs, forest)

    // Construct box bounds for QP:
    // - If security's equivalence group is blacklisted, upper bound = w_post[i] (no buying!)
    // - Also discourage selling deeply embedded-gain lots unless TE requires it
    let n = secs.length()
    let lower : Array[Double] = Array::make(n, 0.0)
    let upper : Array[Double] = Array::make(n, cfg.max_weight)
    let gain_ratio : Array[Double] = Array::make(n, 0.0)
    let mut bl_count = 0

    for i = 0; i < n; i = i + 1 {
      let sec = secs[i]
      if ledger.is_group_blacklisted(sec.equiv_group, day) {
        upper[i] = if w_post[i] < cfg.max_weight { w_post[i] } else { cfg.max_weight }
        bl_count = bl_count + 1
      }
      let lots = forest[i]
      let mut tot_sh = 0.0
      let mut tot_basis = 0.0
      for j = 0; j < lots.length(); j = j + 1 {
        if lots[j].account == AccountKind::Taxable {
          tot_sh = tot_sh + lots[j].shares
          tot_basis = tot_basis + lots[j].shares * lots[j].cost_basis_per_share
        }
      }
      if tot_sh > 0.0 {
        let avg_b = tot_basis / tot_sh
        let gr = (sec.price - avg_b) / sec.price
        gain_ratio[i] = if gr > 0.0 { gr } else { 0.0 }
      }
    }

    // Typed function reference capturing gain_ratio & config for QP tax-drag gradient
    let tax_penalty_fn = fn(idx : Int, dw : Double) -> Double {
      if dw < 0.0 {
        -0.0025 * gain_ratio[idx] * cfg.lt_tax_rate
      } else {
        0.0
      }
    }

    let mut w_opt = solve_rebalance_qp(
      w_post,
      w_bench,
      cov,
      lower,
      upper,
      cfg.turnover_penalty,
      tax_penalty_fn,
    )
    let mut post_te = eval_tracking_error_bps(w_opt, w_bench, cov)
    // If ex-ante tracking error exceeds cfg.te_limit_bps, blend toward capped benchmark projection
    if post_te > cfg.te_limit_bps {
      let blend = cfg.te_limit_bps / post_te
      let blended : Array[Double] = Array::make(n, 0.0)
      for i = 0; i < n; i = i + 1 {
        blended[i] = blend * w_opt[i] + (1.0 - blend) * w_bench[i]
      }
      w_opt = project_capped_simplex(blended, lower, upper)
      post_te = eval_tracking_error_bps(w_opt, w_bench, cov)
    }
    let turnover = apply_rebalance_trades(
      day,
      secs,
      forest,
      ledger,
      w_opt,
      nav_pre,
      next_lot_id,
    )

    let metrics : QuarterMetrics = {
      quarter: q,
      harvested_st_loss: st_loss,
      harvested_lt_loss: lt_loss,
      disallowed_wash_loss: disallowed,
      realized_tax_alpha: tax_alpha,
      post_te_bps: post_te,
      turnover,
      blacklisted_groups: bl_count,
    }

    // Accumulate exact quantized financial metrics & buffer digest
    checksum = fnv_mix(checksum, metrics.quarter.to_uint64())
    checksum = fnv_mix(checksum, decisions.length().to_uint64())
    checksum = fnv_mix(checksum, metrics.blacklisted_groups.to_uint64())
    for d = 0; d < decisions.length(); d = d + 1 {
      let dec = decisions[d]
      checksum = fnv_mix(checksum, dec.lot_id.to_uint64())
      checksum = fnv_mix(checksum, dec.sec_id.to_uint64())
      checksum = fnv_mix(checksum, (dec.sold_shares * 1000.0).to_int64().reinterpret_as_uint64())
      checksum = fnv_mix(checksum, (dec.realized_pnl * 100.0).to_int64().reinterpret_as_uint64())
      checksum = fnv_mix(checksum, (dec.disallowed_loss * 100.0).to_int64().reinterpret_as_uint64())
      checksum = fnv_mix(checksum, (dec.tax_benefit * 100.0).to_int64().reinterpret_as_uint64())
      checksum = fnv_mix(checksum, (dec.tcost * 100.0).to_int64().reinterpret_as_uint64())
      if dec.is_short_term {
        checksum = fnv_mix(checksum, 1UL)
      }
    }
    let mut wash_adj_cnt = 0
    for i = 0; i < forest.length(); i = i + 1 {
      for j = 0; j < forest[i].length(); j = j + 1 {
        let lot = forest[i][j]
        let _ = lot.sec_id
        if lot.wash_adjusted {
          wash_adj_cnt = wash_adj_cnt + 1
        }
      }
    }
    checksum = fnv_mix(checksum, wash_adj_cnt.to_uint64())
    checksum = fnv_mix(checksum, (metrics.harvested_st_loss * 100.0).to_int64().reinterpret_as_uint64())
    checksum = fnv_mix(checksum, (metrics.harvested_lt_loss * 100.0).to_int64().reinterpret_as_uint64())
    checksum = fnv_mix(checksum, (metrics.disallowed_wash_loss * 100.0).to_int64().reinterpret_as_uint64())
    checksum = fnv_mix(checksum, (metrics.realized_tax_alpha * 100.0).to_int64().reinterpret_as_uint64())
    checksum = fnv_mix(checksum, (metrics.post_te_bps * 100.0).to_int64().reinterpret_as_uint64())
    checksum = fnv_mix(checksum, (metrics.turnover * 10000.0).to_int64().reinterpret_as_uint64())

    report.write_int64_le((metrics.realized_tax_alpha * 100.0).to_int64())
    for i = 0; i < w_opt.length(); i = i + 1 {
      checksum = fnv_mix(checksum, (w_opt[i] * 1000000.0).to_int64().reinterpret_as_uint64())
    }
  }

  let bytes = report.to_bytes()
  for i = 0; i < bytes.length(); i = i + 1 {
    checksum = fnv_mix(checksum, bytes[i].to_uint64())
  }
  checksum
}
