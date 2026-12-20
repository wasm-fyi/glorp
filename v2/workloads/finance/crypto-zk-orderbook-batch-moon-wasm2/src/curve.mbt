/// Linearizes an AMM constant-product pool into discrete virtual bid/ask step slices
/// around its current spot price p0 = (reserve_quote * price_scale) / reserve_base.
pub fn expand_amm_slices(pool : AmmPool, next_id : Int) -> Array[Order] {
  let slices : Array[Order] = []
  let scale = @bigint.BigInt::from_int64(price_scale)
  let spot_bi = (pool.reserve_quote * scale) / pool.reserve_base
  let spot = spot_bi.to_int64()

  // Generate 6 buy ticks below spot and 6 sell ticks above spot (each ~35 bps step)
  for k = 1; k <= 6; k = k + 1 {
    let bps_step = k.to_int64() * 35L
    let bid_p = spot * (10000L - bps_step) / 10000L
    let ask_p = spot * (10000L + bps_step) / 10000L
    let slice_qty = (pool.reserve_base / @bigint.BigInt::from_int(80)).to_int64()

    slices.push({
      id: next_id + k * 2 - 1,
      trader: -1 - pool.pair_id,
      base_asset: pool.base_asset,
      quote_asset: pool.quote_asset,
      side: Buy,
      kind: AmmSlice,
      limit_price: bid_p,
      amount_base: slice_qty,
      fee_bps: pool.fee_bps,
    })
    slices.push({
      id: next_id + k * 2,
      trader: -1 - pool.pair_id,
      base_asset: pool.base_asset,
      quote_asset: pool.quote_asset,
      side: Sell,
      kind: AmmSlice,
      limit_price: ask_p,
      amount_base: slice_qty,
      fee_bps: pool.fee_bps,
    })
  }
  slices
}

fn sort_int64_dedup(vals : Array[Int64]) -> Array[Int64] {
  vals.sort()
  let out : Array[Int64] = []
  for i = 0; i < vals.length(); i = i + 1 {
    if out.length() == 0 || out[out.length() - 1] != vals[i] {
      out.push(vals[i])
    }
  }
  out
}

/// Evaluates cumulative demand D(p) and supply S(p) at candidate price `p`
pub fn eval_demand_supply(orders : Array[Order], p : Int64) -> (Int64, Int64) {
  let mut dem : Int64 = 0L
  let mut sup : Int64 = 0L
  for i = 0; i < orders.length(); i = i + 1 {
    let o = orders[i]
    match o.side {
      Buy => if o.limit_price >= p { dem = dem + o.amount_base }
      Sell => if o.limit_price <= p { sup = sup + o.amount_base }
    }
  }
  (dem, sup)
}

/// Finds uniform clearing price maximizing matched volume min(D(p), S(p)),
/// then minimizing |D(p) - S(p)|, breaking ties toward midpoint of crossing ticks.
pub fn find_uniform_clearing_price(orders : Array[Order]) -> (Int64, Int64, Int64) {
  let raw_prices : Array[Int64] = []
  for i = 0; i < orders.length(); i = i + 1 {
    raw_prices.push(orders[i].limit_price)
  }
  let ticks = sort_int64_dedup(raw_prices)
  if ticks.length() == 0 {
    return (0L, 0L, 0L)
  }

  let mut best_p = ticks[0]
  let mut best_vol : Int64 = -1L
  let mut best_imb : Int64 = 0x7FFF_FFFF_FFFF_FFFFL

  for i = 0; i < ticks.length(); i = i + 1 {
    let p = ticks[i]
    let (dem, sup) = eval_demand_supply(orders, p)
    let vol = if dem < sup { dem } else { sup }
    let imb = if dem >= sup { dem - sup } else { sup - dem }
    if vol > best_vol || (vol == best_vol && imb < best_imb) {
      best_vol = vol
      best_imb = imb
      best_p = p
    }
  }
  (best_p, best_vol, best_imb)
}
