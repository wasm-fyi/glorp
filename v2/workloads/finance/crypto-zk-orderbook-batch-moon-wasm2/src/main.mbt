fn splitmix(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + 0x9E3779B97F4A7C15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

fn generate_batch_orders(
  epoch : Int,
  pair_idx : Int,
  base_asset : Int,
  quote_asset : Int,
  ref_price : Int64,
  rng : Ref[UInt64],
) -> Array[Order] {
  let orders : Array[Order] = []
  let n_orders = 36
  for i = 0; i < n_orders; i = i + 1 {
    let r1 = splitmix(rng)
    let r2 = splitmix(rng)
    let side = if (i & 1) == 0 { Buy } else { Sell }
    let kind = if (i % 7) == 0 { FillOrKill } else { Limit }
    let offset_bps = ((r1 % 260UL).to_int64() - 110L)
    let price = match side {
      Buy => ref_price * (10000L + offset_bps) / 10000L
      Sell => ref_price * (10000L - offset_bps) / 10000L
    }
    let qty = 50_000L + ((r2 % 350UL).to_int64()) * 1_000L
    let trader = ((r1 >> 16) % num_traders.to_uint64()).to_int()
    orders.push({
      id: epoch * 1000 + pair_idx * 100 + i,
      trader,
      base_asset,
      quote_asset,
      side,
      kind,
      limit_price: price,
      amount_base: qty,
      fee_bps: if kind == FillOrKill { 8L } else { 5L },
    })
  }
  orders
}

pub fn benchmark() -> UInt64 {
  let ledger = Ledger::new()
  let pools : Array[AmmPool] = [
    {
      pair_id: 0,
      base_asset: 0,
      quote_asset: 1,
      reserve_base: @bigint.BigInt::from_int64(25_000_000L),
      reserve_quote: @bigint.BigInt::from_int64(82_500_000_000L),
      fee_bps: 4L,
    },
    {
      pair_id: 1,
      base_asset: 2,
      quote_asset: 1,
      reserve_base: @bigint.BigInt::from_int64(12_000_000L),
      reserve_quote: @bigint.BigInt::from_int64(78_000_000_000L),
      fee_bps: 4L,
    },
    {
      pair_id: 2,
      base_asset: 3,
      quote_asset: 0,
      reserve_base: @bigint.BigInt::from_int64(45_000_000L),
      reserve_quote: @bigint.BigInt::from_int64(13_500_000L),
      fee_bps: 5L,
    },
  ]

  let rng : Ref[UInt64] = { val: 0x3C6EF372FE94F82BUL }
  let mut digest = 14695981039346656037UL
  let mut invariant_passes : Int = 0

  for epoch = 0; epoch < 14; epoch = epoch + 1 {
    for p_idx = 0; p_idx < pools.length(); p_idx = p_idx + 1 {
      let pool = pools[p_idx]
      let pre_totals = ledger.total_supply(pools)
      let spot = ((pool.reserve_quote * @bigint.BigInt::from_int64(price_scale)) / pool.reserve_base).to_int64()
      let orders = generate_batch_orders(epoch, p_idx, pool.base_asset, pool.quote_asset, spot, rng)
      let out = clear_batch(orders, pool, ledger)
      let report = verify_batch_invariants(pre_totals, ledger, pools)

      if report.conservation_ok && report.non_negative_ok {
        invariant_passes = invariant_passes + 1
      }

      digest = mix64(digest, out.clearing_price.reinterpret_as_uint64())
      digest = mix64(digest, out.matched_volume.reinterpret_as_uint64())
      digest = mix64(digest, out.imbalance.reinterpret_as_uint64())
      digest = mix64(digest, out.fills.length().to_uint64())
      digest = mix64(digest, out.rejected_fok.to_uint64())
      digest = mix64(digest, report.state_root)
    }
  }

  digest = mix64(digest, invariant_passes.to_uint64())
  digest
}
