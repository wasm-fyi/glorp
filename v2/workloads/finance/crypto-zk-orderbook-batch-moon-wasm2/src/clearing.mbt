/// Clears a batch of orders + optional AMM virtual liquidity at a uniform price,
/// enforcing Fill-Or-Kill constraints iteratively and returning exact BigInt settlements.
pub fn clear_batch(
  raw_orders : Array[Order],
  pool : AmmPool,
  ledger : Ledger,
) -> ClearingOutcome {
  let active : Array[Order] = []
  for i = 0; i < raw_orders.length(); i = i + 1 {
    active.push(raw_orders[i])
  }
  let amm_slices = expand_amm_slices(pool, 900000)
  for i = 0; i < amm_slices.length(); i = i + 1 {
    active.push(amm_slices[i])
  }

  let mut rejected_fok = 0
  let mut final_p = 0L
  let mut final_vol = 0L
  let mut final_imb = 0L

  // Iteratively prune infeasible Fill-Or-Kill orders on the rationed side
  for _round = 0; _round < 6; _round = _round + 1 {
    let (cp, mvol, imb) = find_uniform_clearing_price(active)
    final_p = cp
    final_vol = mvol
    final_imb = imb
    if mvol <= 0L {
      break
    }
    let (dem, sup) = eval_demand_supply(active, cp)
    let mut dropped = false
    let next_active : Array[Order] = []

    for i = 0; i < active.length(); i = i + 1 {
      let o = active[i]
      let eligible = match o.side {
        Buy => o.limit_price >= cp
        Sell => o.limit_price <= cp
      }
      if eligible && o.kind == FillOrKill {
        let side_total = match o.side {
          Buy => dem
          Sell => sup
        }
        // Rationed side cannot guarantee 100% fill if side_total > mvol
        if side_total > mvol {
          rejected_fok = rejected_fok + 1
          dropped = true
          continue
        }
      }
      next_active.push(o)
    }
    if not(dropped) {
      break
    }
    active.clear()
    for i = 0; i < next_active.length(); i = i + 1 {
      active.push(next_active[i])
    }
  }

  let fills : Array[FillRecord] = []
  if final_vol <= 0L {
    return {
      clearing_price: final_p,
      matched_volume: 0L,
      imbalance: final_imb,
      fills,
      rejected_fok,
    }
  }

  // Compute deterministic pro-rata allocation on each side so sum(buy fills) == sum(sell fills)
  let buy_elig : Array[Order] = []
  let sell_elig : Array[Order] = []
  let mut buy_cap : Int64 = 0L
  let mut sell_cap : Int64 = 0L

  for i = 0; i < active.length(); i = i + 1 {
    let o = active[i]
    match o.side {
      Buy => if o.limit_price >= final_p {
        buy_elig.push(o)
        buy_cap = buy_cap + o.amount_base
      }
      Sell => if o.limit_price <= final_p {
        sell_elig.push(o)
        sell_cap = sell_cap + o.amount_base
      }
    }
  }

  let target_vol = if buy_cap < sell_cap { buy_cap } else { sell_cap }
  if target_vol <= 0L {
    return {
      clearing_price: final_p,
      matched_volume: 0L,
      imbalance: final_imb,
      fills,
      rejected_fok,
    }
  }

  let buy_fills = allocate_side_pro_rata(buy_elig, buy_cap, target_vol)
  let sell_fills = allocate_side_pro_rata(sell_elig, sell_cap, target_vol)

  // Settle exact BigInt transfers against Ledger and AMM Pool
  let p_bi = @bigint.BigInt::from_int64(final_p)
  let scale_bi = @bigint.BigInt::from_int64(price_scale)
  let ten_k = @bigint.BigInt::from_int(10000)

  for i = 0; i < buy_elig.length(); i = i + 1 {
    let qty = buy_fills[i]
    if qty <= 0L {
      continue
    }
    let o = buy_elig[i]
    let base_bi = @bigint.BigInt::from_int64(qty)
    let quote_bi = (base_bi * p_bi) / scale_bi
    let fee_bi = (quote_bi * @bigint.BigInt::from_int64(o.fee_bps)) / ten_k

    // Buyer pays quote_bi + fee_bi, receives base_bi
    apply_delta(ledger, pool, o.trader, o.base_asset, base_bi)
    apply_delta(ledger, pool, o.trader, o.quote_asset, -(quote_bi + fee_bi))
    ledger.vault[o.quote_asset] = ledger.vault[o.quote_asset] + fee_bi

    fills.push({
      order_id: o.id,
      trader: o.trader,
      side: Buy,
      filled_base: qty,
      quote_paid_or_rcvd: quote_bi,
      fee_quote: fee_bi,
    })
  }

  for i = 0; i < sell_elig.length(); i = i + 1 {
    let qty = sell_fills[i]
    if qty <= 0L {
      continue
    }
    let o = sell_elig[i]
    let base_bi = @bigint.BigInt::from_int64(qty)
    let quote_bi = (base_bi * p_bi) / scale_bi
    let fee_bi = (quote_bi * @bigint.BigInt::from_int64(o.fee_bps)) / ten_k

    // Seller delivers base_bi, receives quote_bi - fee_bi
    apply_delta(ledger, pool, o.trader, o.base_asset, -base_bi)
    apply_delta(ledger, pool, o.trader, o.quote_asset, quote_bi - fee_bi)
    ledger.vault[o.quote_asset] = ledger.vault[o.quote_asset] + fee_bi

    fills.push({
      order_id: o.id,
      trader: o.trader,
      side: Sell,
      filled_base: qty,
      quote_paid_or_rcvd: quote_bi,
      fee_quote: fee_bi,
    })
  }

  {
    clearing_price: final_p,
    matched_volume: target_vol,
    imbalance: final_imb,
    fills,
    rejected_fok,
  }
}

fn allocate_side_pro_rata(
  elig : Array[Order],
  side_cap : Int64,
  target_vol : Int64,
) -> Array[Int64] {
  let out = Array::make(elig.length(), 0L)
  if side_cap <= target_vol {
    for i = 0; i < elig.length(); i = i + 1 {
      out[i] = elig[i].amount_base
    }
    return out
  }
  let mut allocated : Int64 = 0L
  for i = 0; i < elig.length(); i = i + 1 {
    let q = (elig[i].amount_base * target_vol) / side_cap
    out[i] = q
    allocated = allocated + q
  }
  // Distribute integer remainder deterministically to first eligible orders with headroom
  let mut rem = target_vol - allocated
  for i = 0; i < elig.length() && rem > 0L; i = i + 1 {
    let room = elig[i].amount_base - out[i]
    if room > 0L {
      let give = if room < rem { room } else { rem }
      out[i] = out[i] + give
      rem = rem - give
    }
  }
  out
}

fn apply_delta(
  ledger : Ledger,
  pool : AmmPool,
  trader : Int,
  asset : Int,
  delta : @bigint.BigInt,
) -> Unit {
  if trader < 0 {
    if asset == pool.base_asset {
      pool.reserve_base = pool.reserve_base + delta
    } else if asset == pool.quote_asset {
      pool.reserve_quote = pool.reserve_quote + delta
    }
    return
  }
  match ledger.balances.get(trader) {
    Some(row) => row[asset] = row[asset] + delta
    None => ()
  }
}
