// ============================================================================
// Security Universe, Factor Covariance Matrix & Multi-Account Tax-Lot Forest
// ============================================================================

const NUM_SECURITIES : Int = 48
const NUM_SECTORS : Int = 8
const NUM_EQUIV_GROUPS : Int = 16

fn build_securities(rng : Ref[UInt64]) -> Array[Security] {
  let secs : Array[Security] = []
  let raw_w : Array[Double] = []
  let mut w_sum = 0.0
  for i = 0; i < NUM_SECURITIES; i = i + 1 {
    let u = 0.4 + 1.8 * rand_uniform(rng)
    raw_w.push(u)
    w_sum = w_sum + u
  }
  for i = 0; i < NUM_SECURITIES; i = i + 1 {
    let sector = i % NUM_SECTORS
    let equiv_group = i % NUM_EQUIV_GROUPS
    let beta = 0.72 + 0.58 * rand_uniform(rng)
    let sector_load = 0.38 + 0.35 * rand_uniform(rng)
    let idio_vol = 0.14 + 0.16 * rand_uniform(rng)
    let spread_bps = 1.8 + 5.4 * (i % 5).to_double()
    let price = 42.0 + 185.0 * rand_uniform(rng)
    secs.push({
      id: i,
      sector,
      equiv_group,
      bench_weight: raw_w[i] / w_sum,
      beta,
      sector_load,
      idio_vol,
      spread_bps,
      price,
    })
  }
  secs
}

// Build 48x48 positive-definite annualized covariance matrix:
// Sigma = sigma_mkt^2 * beta*beta^T + sum_s sigma_sec[s]^2 * L_s*L_s^T + diag(idio_vol^2)
fn build_covariance(secs : Array[Security]) -> Array[Array[Double]] {
  let n = secs.length()
  let sigma_mkt2 = 0.16 * 0.16
  let sigma_sec2 = 0.09 * 0.09
  let cov : Array[Array[Double]] = []
  for i = 0; i < n; i = i + 1 {
    let row : Array[Double] = Array::make(n, 0.0)
    for j = 0; j < n; j = j + 1 {
      let mut v = sigma_mkt2 * secs[i].beta * secs[j].beta
      if secs[i].sector == secs[j].sector {
        v = v + sigma_sec2 * secs[i].sector_load * secs[j].sector_load
      }
      if i == j {
        v = v + secs[i].idio_vol * secs[i].idio_vol
      }
      row[j] = v
    }
    cov.push(row)
  }
  cov
}

// Populate initial multi-account tax-lot forest (Taxable + IRA DRIP/cross-buys)
fn build_initial_lots(
  secs : Array[Security],
  total_nav : Double,
  rng : Ref[UInt64]
) -> (Array[Array[TaxLot]], Array[PurchaseEvent], Ref[Int]) {
  let forest : Array[Array[TaxLot]] = []
  let purchases : Array[PurchaseEvent] = []
  let next_lot_id : Ref[Int] = { val: 1 }

  for i = 0; i < secs.length(); i = i + 1 {
    let sec = secs[i]
    let target_val = total_nav * sec.bench_weight * (0.85 + 0.30 * rand_uniform(rng))
    let lots : Array[TaxLot] = []
    let num_lots = 5 + (i % 4)
    let shares_total = target_val / sec.price
    let mut rem_shares = shares_total

    for k = 0; k < num_lots; k = k + 1 {
      let frac = if k == num_lots - 1 {
        rem_shares
      } else {
        let f = rem_shares * (0.18 + 0.22 * rand_uniform(rng))
        rem_shares = rem_shares - f
        f
      }
      // Spread acquisition dates across [-720, -8] days before day 0
      let acq_day = -720 + k * 95 + (i * 17 + k * 13) % 60
      let basis_mult = 0.82 + 0.44 * rand_uniform(rng)
      let basis = sec.price * basis_mult
      let acct = if k == num_lots - 1 && (i % 6 == 0) {
        AccountKind::TraditionalIRA
      } else {
        AccountKind::Taxable
      }
      let is_drip = k == num_lots - 1 && (i % 3 == 0)
      let lot : TaxLot = {
        lot_id: next_lot_id.val,
        sec_id: i,
        account: acct,
        shares: frac,
        cost_basis_per_share: basis,
        acq_day,
        is_drip,
        wash_adjusted: false,
      }
      next_lot_id.val = next_lot_id.val + 1
      lots.push(lot)

      if acq_day >= -30 {
        purchases.push({
          day: acq_day,
          sec_id: i,
          equiv_group: sec.equiv_group,
          account: acct,
          shares: frac,
          wash_consumed: 0.0,
        })
      }
    }
    forest.push(lots)
  }
  (forest, purchases, next_lot_id)
}

fn step_market_prices(
  secs : Array[Security],
  rng : Ref[UInt64],
  quarter : Int
) -> Unit {
  let mkt_shock = match quarter {
    0 => -0.085
    1 => 0.062
    2 => -0.105
    _ => 0.048
  }
  let sec_shocks : Array[Double] = []
  for s = 0; s < NUM_SECTORS; s = s + 1 {
    sec_shocks.push(0.055 * rand_normal_approx(rng))
  }
  for i = 0; i < secs.length(); i = i + 1 {
    let sec = secs[i]
    let idio = sec.idio_vol * 0.5 * rand_normal_approx(rng)
    let ret = sec.beta * mkt_shock + sec.sector_load * sec_shocks[sec.sector] + idio
    let clamped = if ret < -0.45 { -0.45 } else if ret > 0.65 { 0.65 } else { ret }
    sec.price = sec.price * (1.0 + clamped)
    if sec.price < 4.0 {
      sec.price = 4.0
    }
  }
}
