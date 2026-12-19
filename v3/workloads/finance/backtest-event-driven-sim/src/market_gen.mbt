// Correlated Multi-Asset Market Data Generator (Regime-Switching Volatility + Cointegrated Pairs)

pub let num_symbols : Int = 6
pub let num_bars : Int = 520
pub let bar_interval_us : Int64 = 60_000_000L // 1-minute bars

pub struct MarketSeedResult {
  queue : @priority_queue.PriorityQueue[SimEvent]
  next_seq : Int
  initial_prices : Array[Double]
}

pub fn seed_market_events(rng : Rng) -> MarketSeedResult {
  let queue : @priority_queue.PriorityQueue[SimEvent] = @priority_queue.PriorityQueue(
    [],
  )
  let base_prices : Array[Double] = [185.0, 182.5, 76.4, 75.8, 108.2, 107.9]
  let prices : Array[Double] = [185.0, 182.5, 76.4, 75.8, 108.2, 107.9]
  let vols : Array[Double] = [0.0022, 0.0023, 0.0028, 0.0027, 0.0016, 0.0017]
  let drifts : Array[Double] = [0.00018, 0.00016, -0.00008, -0.00006, 0.00010, 0.00009]
  let base_spread_bps : Array[Double] = [1.8, 2.0, 2.6, 2.5, 1.4, 1.5]
  let adv_bar : Array[Double] = [18000.0, 15500.0, 24000.0, 22000.0, 32000.0, 30000.0]

  let mut seq = 1
  let mut regime_vol = 1.0
  let mut market_factor = 0.0

  for b = 0; b < num_bars; b = b + 1 {
    let bar_start_ts = (b.to_int64() + 1L) * bar_interval_us

    // Regime-switching volatility cluster (calm vs stressed market)
    if b % 45 == 20 {
      regime_vol = 1.85
    } else if b % 45 == 35 {
      regime_vol = 0.85
    } else {
      regime_vol = regime_vol * 0.96 + 1.0 * 0.04
    }

    // Shared market factor + sector trends
    market_factor = market_factor * 0.45 + rng.next_normal() * 0.0014 * regime_vol
    let pair_factors : Array[Double] = [
      rng.next_normal() * 0.0018 * regime_vol,
      rng.next_normal() * 0.0021 * regime_vol,
      rng.next_normal() * 0.0013 * regime_vol,
    ]

    for sym = 0; sym < num_symbols; sym = sym + 1 {
      let open = prices[sym]
      let pair_idx = sym / 2
      let partner = if sym % 2 == 0 { sym + 1 } else { sym - 1 }

      // Cointegration pull toward partner ratio so pairs-trading strategy has real signal
      let ratio_now = prices[sym] / prices[partner]
      let ratio_eq = base_prices[sym] / base_prices[partner]
      let mean_rev = (ratio_eq - ratio_now) * 0.085

      // Trend wave + idiosyncratic noise + occasional jump shock
      let wave = @math.sin((b.to_double() + sym.to_double() * 7.0) * 0.065) * 0.00055
      let jump = if rng.next_f64() < 0.025 {
        rng.next_normal() * 0.0075 * regime_vol
      } else {
        0.0
      }

      // Generate 3 intra-bar L1 quote ticks that trace the path from open to close
      let mut cur = open
      let mut hi = open
      let mut lo = open
      let mut vwap_num = 0.0
      let mut vol_sum = 0.0

      for sub = 0; sub < 3; sub = sub + 1 {
        let step_ret = (drifts[sym] + wave + mean_rev + market_factor + pair_factors[pair_idx]) / 3.0 +
          rng.next_normal() * vols[sym] * regime_vol * 0.62 +
          (if sub == 1 { jump } else { 0.0 })
        cur = max_f64(1.0, cur * (1.0 + step_ret))
        if cur > hi {
          hi = cur
        }
        if cur < lo {
          lo = cur
        }

        let spread_half = cur * (base_spread_bps[sym] * 0.0001) * (0.5 + 0.35 * regime_vol)
        let bid = max_f64(0.01, cur - spread_half)
        let ask = cur + spread_half
        let depth_scale = max_f64(0.35, 1.4 - 0.3 * regime_vol + rng.next_f64() * 0.8)
        let bid_sz = (120.0 + adv_bar[sym] * 0.012) * depth_scale
        let ask_sz = (120.0 + adv_bar[sym] * 0.012) * (0.65 + rng.next_f64() * 0.7)

        let sub_vol = adv_bar[sym] * (0.25 + rng.next_f64() * 0.20) * regime_vol
        vwap_num = vwap_num + cur * sub_vol
        vol_sum = vol_sum + sub_vol

        let quote_ts = bar_start_ts + (sub.to_int64() + 1L) * 15_000_000L + sym.to_int64() * 110L
        queue.push({
          ts_us: quote_ts,
          seq,
          payload: QuoteTick({ sym, bid, ask, bid_size: bid_sz, ask_size: ask_sz }),
        })
        seq = seq + 1
      }

      // Close bar slightly past last quote
      prices[sym] = cur
      let vwap = vwap_num / max_f64(1.0, vol_sum)
      let bar_ts = bar_start_ts + 58_000_000L + sym.to_int64() * 90L
      queue.push({
        ts_us: bar_ts,
        seq,
        payload: MarketBar({
          sym,
          bar_idx: b,
          open,
          high: hi,
          low: lo,
          close: cur,
          volume: vol_sum,
          vwap,
        }),
      })
      seq = seq + 1
    }

    // Periodic mark-to-market risk audit every 10 bars
    if b % 10 == 9 {
      let audit_ts = bar_start_ts + 59_500_000L
      queue.push({ ts_us: audit_ts, seq, payload: RiskAudit(audit_ts) })
      seq = seq + 1
    }
  }

  { queue, next_seq: seq, initial_prices: base_prices }
}
