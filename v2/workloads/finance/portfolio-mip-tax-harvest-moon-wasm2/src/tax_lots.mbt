// ============================================================================
// Tax-Lot Forest Selection & Tax-Alpha Harvesting Engine
// ============================================================================

priv struct LotCandidate {
  sec_id : Int
  lot_idx : Int
  tax_alpha : Double
  is_short_term : Bool
  unrealized_loss : Double
  tcost : Double
}

fn score_lot_alpha(
  lot : TaxLot,
  sec : Security,
  day : Int,
  cfg : RebalanceConfig
) -> (Double, Bool, Double, Double) {
  let unrealized_pnl = (sec.price - lot.cost_basis_per_share) * lot.shares
  if unrealized_pnl >= 0.0 {
    return (-1.0e9, false, 0.0, 0.0)
  }
  let loss = -unrealized_pnl
  let held_days = day - lot.acq_day
  let is_st = held_days <= 365
  let rate = if is_st { cfg.st_tax_rate } else { cfg.lt_tax_rate }
  let gross_val = sec.price * lot.shares
  let tcost = gross_val * ((sec.spread_bps * 0.5 + cfg.commission_bps) * 1.0e-4)
  let tax_alpha = loss * rate - tcost
  (tax_alpha, is_st, loss, tcost)
}

// Harvest tax losses across the taxable lot forest in descending tax-alpha order
// while enforcing lookback wash-sale filtering and 30-day forward blacklists.
fn harvest_tax_losses(
  day : Int,
  secs : Array[Security],
  forest : Array[Array[TaxLot]],
  ledger : WashSaleLedger,
  cfg : RebalanceConfig,
  max_harvest_turnover_val : Double
) -> (Array[HarvestDecision], Double, Double, Double, Double) {
  let cands : Array[LotCandidate] = []
  for i = 0; i < forest.length(); i = i + 1 {
    let sec = secs[i]
    let lots = forest[i]
    for j = 0; j < lots.length(); j = j + 1 {
      let lot = lots[j]
      if lot.account != AccountKind::Taxable || lot.shares <= 1.0e-6 {
        continue
      }
      // DRIP lots acquired inside 30 days require extra wash-sale caution
      let is_recent_drip = lot.is_drip && (day - lot.acq_day) <= 30
      if is_recent_drip {
        continue
      }
      let (alpha, is_st, loss, tcost) = score_lot_alpha(lot, sec, day, cfg)
      if alpha >= cfg.min_harvest_alpha {
        cands.push({
          sec_id: i,
          lot_idx: j,
          tax_alpha: alpha,
          is_short_term: is_st,
          unrealized_loss: loss,
          tcost,
        })
      }
    }
  }

    // Insertion sort by descending tax_alpha (deterministic tie-break by lot_idx)
  for i = 1; i < cands.length(); i = i + 1 {
    let key = cands[i]
    let mut k = i - 1
    while k >= 0 && cands[k].tax_alpha < key.tax_alpha {
      cands[k + 1] = cands[k]
      k = k - 1
    }
    cands[k + 1] = key
  }
  ignore(cands.length())

  let decisions : Array[HarvestDecision] = []
  let mut used_turnover = 0.0
  let mut st_loss_sum = 0.0
  let mut lt_loss_sum = 0.0
  let mut disallowed_sum = 0.0
  let mut total_alpha = 0.0

  for i = 0; i < cands.length(); i = i + 1 {
    let c = cands[i]
    let sec = secs[c.sec_id]
    let lot = forest[c.sec_id][c.lot_idx]
    if lot.shares <= 1.0e-6 {
      continue
    }
    // Skip negligible tax-loss lots under $25 unrealized loss or dominated by transaction cost
    if c.unrealized_loss < 25.0 || c.tcost > c.tax_alpha {
      continue
    }
    let lot_val = lot.shares * sec.price
    if used_turnover + lot_val > max_harvest_turnover_val {
      continue
    }

    // Check lookback wash-sale exposure; skip full harvest if > 65% tainted
    let tainted = ledger.lookback_tainted_shares(day, sec.equiv_group)
    let sell_shares = if tainted > 0.65 * lot.shares {
      continue
    } else if tainted > 0.0 && lot.shares - tainted > 1.0 {
      lot.shares - tainted
    } else {
      lot.shares
    }

    let loss_per_share = lot.cost_basis_per_share - sec.price
    let realized_pnl = -loss_per_share * sell_shares
    let disallowed = ledger.apply_lookback_wash(
      day,
      sec.equiv_group,
      sell_shares,
      loss_per_share,
      forest,
    )
    let allowed_loss = (-realized_pnl) - disallowed
    let rate = if c.is_short_term { cfg.st_tax_rate } else { cfg.lt_tax_rate }
    let tcost = (sell_shares * sec.price) *
      ((sec.spread_bps * 0.5 + cfg.commission_bps) * 1.0e-4)
    let benefit = allowed_loss * rate - tcost

    if benefit <= 0.0 {
      continue
    }

    // Execute lot sale and blacklist equivalence group for 30 days
    lot.shares = lot.shares - sell_shares
    used_turnover = used_turnover + sell_shares * sec.price
    ledger.blacklist_group(sec.equiv_group, day + 30)

    if c.is_short_term {
      st_loss_sum = st_loss_sum + allowed_loss
    } else {
      lt_loss_sum = lt_loss_sum + allowed_loss
    }
    disallowed_sum = disallowed_sum + disallowed
    total_alpha = total_alpha + benefit

    decisions.push({
      lot_id: lot.lot_id,
      sec_id: c.sec_id,
      sold_shares: sell_shares,
      realized_pnl,
      is_short_term: c.is_short_term,
      disallowed_loss: disallowed,
      tax_benefit: benefit,
      tcost,
    })
  }

  // Prune fully liquidated lots in-place
  for i = 0; i < forest.length(); i = i + 1 {
    let old = forest[i]
    let kept : Array[TaxLot] = []
    for j = 0; j < old.length(); j = j + 1 {
      if old[j].shares > 1.0e-6 {
        kept.push(old[j])
      }
    }
    forest[i] = kept
  }

  (decisions, st_loss_sum, lt_loss_sum, disallowed_sum, total_alpha)
}

fn compute_weights_from_forest(
  secs : Array[Security],
  forest : Array[Array[TaxLot]]
) -> (Array[Double], Double) {
  let n = secs.length()
  let vals : Array[Double] = Array::make(n, 0.0)
  let mut nav = 0.0
  for i = 0; i < n; i = i + 1 {
    let lots = forest[i]
    let mut sh = 0.0
    for j = 0; j < lots.length(); j = j + 1 {
      if lots[j].account == AccountKind::Taxable {
        sh = sh + lots[j].shares
      }
    }
    let v = sh * secs[i].price
    vals[i] = v
    nav = nav + v
  }
  let w : Array[Double] = Array::make(n, 0.0)
  if nav > 0.0 {
    for i = 0; i < n; i = i + 1 {
      w[i] = vals[i] / nav
    }
  }
  (w, nav)
}
