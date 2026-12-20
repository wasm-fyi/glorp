// Multi-Strategy Quantitative Trading Suite (Momentum, Mean-Reversion, Pairs Stat-Arb)
// Dispatched via WasmGC typed function references

pub struct StrategyCallbacks {
  submit_order : (Int, Int, Side, Double, OrderType, TimeInForce, Int64) -> Int
  cancel_order : (Int, Int, Int64) -> Unit
  get_pos : (Int, Int) -> Double
}

// -----------------------------------------------------------------------------
// Strategy 0: Dual-EMA + Donchian Trend Momentum with Volatility Sizing
// -----------------------------------------------------------------------------
pub struct MomentumState {
  fast_ema : Array[Double]
  slow_ema : Array[Double]
  atr_ema : Array[Double]
  high_win : Array[@deque.Deque[Double]]
  low_win : Array[@deque.Deque[Double]]
  bars_seen : Array[Int]
  active_stop_id : Array[Int]
}

pub fn new_momentum_state(initial_prices : Array[Double]) -> MomentumState {
  let fast_ema : Array[Double] = []
  let slow_ema : Array[Double] = []
  let atr_ema : Array[Double] = []
  let high_win : Array[@deque.Deque[Double]] = []
  let low_win : Array[@deque.Deque[Double]] = []
  let bars_seen : Array[Int] = []
  let active_stop_id : Array[Int] = []
  for i = 0; i < initial_prices.length(); i = i + 1 {
    fast_ema.push(initial_prices[i])
    slow_ema.push(initial_prices[i])
    atr_ema.push(initial_prices[i] * 0.004)
    high_win.push(@deque.Deque([]))
    low_win.push(@deque.Deque([]))
    bars_seen.push(0)
    active_stop_id.push(0)
  }
  { fast_ema, slow_ema, atr_ema, high_win, low_win, bars_seen, active_stop_id }
}

pub fn MomentumState::on_bar(
  self : MomentumState,
  bar : BarData,
  ts_us : Int64,
  cb : StrategyCallbacks,
) -> Unit {
  let s = bar.sym
  self.bars_seen[s] = self.bars_seen[s] + 1
  self.fast_ema[s] = self.fast_ema[s] * 0.78 + bar.close * 0.22
  self.slow_ema[s] = self.slow_ema[s] * 0.92 + bar.close * 0.08
  let tr = max_f64(bar.high - bar.low, abs_f64(bar.close - bar.open))
  self.atr_ema[s] = self.atr_ema[s] * 0.88 + tr * 0.12

  let hw = self.high_win[s]
  let lw = self.low_win[s]
  hw.push_back(bar.high)
  lw.push_back(bar.low)
  if hw.length() > 14 {
    let _ = hw.pop_front()
    let _ = lw.pop_front()
  }
  if self.bars_seen[s] < 16 {
    return
  }

  // Donchian channel extremes
  let mut ch_hi = -1.0e18
  let mut ch_lo = 1.0e18
  for i = 0; i < hw.length(); i = i + 1 {
    if hw[i] > ch_hi {
      ch_hi = hw[i]
    }
    if lw[i] < ch_lo {
      ch_lo = lw[i]
    }
  }

  let pos = (cb.get_pos)(0, s)
  let trend = (self.fast_ema[s] - self.slow_ema[s]) / max_f64(1.0, self.slow_ema[s])
  let risk_budget = 850.0
  let target_qty = min_f64(
    320.0,
    max_f64(35.0, risk_budget / max_f64(0.15, self.atr_ema[s] * 2.5)),
  ).floor()

  if trend > 0.0018 && bar.close >= ch_hi * 0.9985 && pos <= 0.0 {
    if self.active_stop_id[s] > 0 {
      (cb.cancel_order)(self.active_stop_id[s], s, ts_us + 200L)
      self.active_stop_id[s] = 0
    }
    let buy_qty = target_qty + abs_f64(pos)
    let _ = (cb.submit_order)(0, s, Buy, buy_qty, Market, IOC, ts_us)
    // Attach trailing StopLimit protective exit
    let stop_p = bar.close - self.atr_ema[s] * 2.2
    let sid = (cb.submit_order)(
      0,
      s,
      Sell,
      target_qty,
      StopLimit(stop_p, stop_p * 0.9985),
      GTC,
      ts_us + 500L,
    )
    self.active_stop_id[s] = sid
  } else if trend < -0.0018 && bar.close <= ch_lo * 1.0015 && pos >= 0.0 {
    if self.active_stop_id[s] > 0 {
      (cb.cancel_order)(self.active_stop_id[s], s, ts_us + 200L)
      self.active_stop_id[s] = 0
    }
    let sell_qty = target_qty + abs_f64(pos)
    let _ = (cb.submit_order)(0, s, Sell, sell_qty, Market, IOC, ts_us)
    let stop_p = bar.close + self.atr_ema[s] * 2.2
    let sid = (cb.submit_order)(
      0,
      s,
      Buy,
      target_qty,
      StopLimit(stop_p, stop_p * 1.0015),
      GTC,
      ts_us + 500L,
    )
    self.active_stop_id[s] = sid
  } else if abs_f64(trend) < 0.0005 && abs_f64(pos) > 1.0 {
    // Flatten on trend exhaustion
    if self.active_stop_id[s] > 0 {
      (cb.cancel_order)(self.active_stop_id[s], s, ts_us + 200L)
      self.active_stop_id[s] = 0
    }
    let close_side = if pos > 0.0 { Sell } else { Buy }
    let _ = (cb.submit_order)(
      0,
      s,
      close_side,
      abs_f64(pos),
      Limit(if pos > 0.0 { bar.close * 0.9992 } else { bar.close * 1.0008 }),
      IOC,
      ts_us,
    )
  }
}

// -----------------------------------------------------------------------------
// Strategy 1: Bollinger / Z-Score Microstructure Mean-Reversion (Passive Maker)
// -----------------------------------------------------------------------------
pub struct MeanRevState {
  mid_win : Array[@deque.Deque[Double]]
  resting_oid : Array[Int]
  resting_ts : Array[Int64]
}

pub fn new_mean_rev_state() -> MeanRevState {
  let mid_win : Array[@deque.Deque[Double]] = []
  let resting_oid : Array[Int] = []
  let resting_ts : Array[Int64] = []
  for i = 0; i < num_symbols; i = i + 1 {
    mid_win.push(@deque.Deque([]))
    resting_oid.push(0)
    resting_ts.push(0L)
  }
  { mid_win, resting_oid, resting_ts }
}

pub fn MeanRevState::on_quote(
  self : MeanRevState,
  q : QuoteData,
  ts_us : Int64,
  cb : StrategyCallbacks,
) -> Unit {
  let s = q.sym
  let mid = 0.5 * (q.bid + q.ask)
  let win = self.mid_win[s]
  win.push_back(mid)
  if win.length() > 36 {
    let _ = win.pop_front()
  }
  if win.length() < 24 {
    return
  }

  // Cancel stale resting quote after 90 seconds
  if self.resting_oid[s] > 0 && ts_us - self.resting_ts[s] > 90_000_000L {
    (cb.cancel_order)(self.resting_oid[s], s, ts_us + 100L)
    self.resting_oid[s] = 0
  }

  let n = win.length().to_double()
  let mut sum = 0.0
  for i = 0; i < win.length(); i = i + 1 {
    sum = sum + win[i]
  }
  let mean = sum / n
  let mut vsum = 0.0
  for i = 0; i < win.length(); i = i + 1 {
    let d = win[i] - mean
    vsum = vsum + d * d
  }
  let std = (vsum / n).sqrt()
  if std < 1.0e-6 {
    return
  }
  let z = (mid - mean) / std
  let pos = (cb.get_pos)(1, s)

  if z < -1.65 && pos < 180.0 && self.resting_oid[s] == 0 {
    // Post passive buy limit at or slightly below bid to earn maker rebate
    let lim = q.bid * 0.9999
    let oid = (cb.submit_order)(1, s, Buy, 60.0, Limit(lim), GTC, ts_us)
    self.resting_oid[s] = oid
    self.resting_ts[s] = ts_us
  } else if z > 1.65 && pos > -180.0 && self.resting_oid[s] == 0 {
    // Post passive sell limit at or slightly above ask
    let lim = q.ask * 1.0001
    let oid = (cb.submit_order)(1, s, Sell, 60.0, Limit(lim), GTC, ts_us)
    self.resting_oid[s] = oid
    self.resting_ts[s] = ts_us
  } else if abs_f64(z) < 0.30 && abs_f64(pos) > 1.0 {
    // Take profit near mean with passive/lightly-crossing limit
    if self.resting_oid[s] > 0 {
      (cb.cancel_order)(self.resting_oid[s], s, ts_us + 80L)
      self.resting_oid[s] = 0
    }
    let side = if pos > 0.0 { Sell } else { Buy }
    let lim = if pos > 0.0 { q.bid * 1.0001 } else { q.ask * 0.9999 }
    let _ = (cb.submit_order)(1, s, side, abs_f64(pos), Limit(lim), IOC, ts_us)
  }
}

pub fn MeanRevState::on_fill(self : MeanRevState, fill : FillReport) -> Unit {
  if fill.strategy_id == 1 && self.resting_oid[fill.sym] == fill.order_id {
    self.resting_oid[fill.sym] = 0
  }
}

// -----------------------------------------------------------------------------
// Strategy 2: Cointegrated Pairs / Statistical Arbitrage Spread Trader
// -----------------------------------------------------------------------------
pub struct PairsArbState {
  last_px : Array[Double]
  spread_win : Array[@deque.Deque[Double]]
  pair_dir : Array[Int] // -1 short spread, 0 flat, +1 long spread
}

pub fn new_pairs_arb_state(initial_prices : Array[Double]) -> PairsArbState {
  let last_px : Array[Double] = []
  for i = 0; i < initial_prices.length(); i = i + 1 {
    last_px.push(initial_prices[i])
  }
  let spread_win : Array[@deque.Deque[Double]] = [
    @deque.Deque([]),
    @deque.Deque([]),
    @deque.Deque([]),
  ]
  let pair_dir : Array[Int] = [0, 0, 0]
  { last_px, spread_win, pair_dir }
}

pub fn PairsArbState::on_bar(
  self : PairsArbState,
  bar : BarData,
  ts_us : Int64,
  cb : StrategyCallbacks,
) -> Unit {
  self.last_px[bar.sym] = bar.close
  // Evaluate pair signal when the odd leg bar closes
  if bar.sym % 2 == 0 {
    return
  }
  let p_idx = bar.sym / 2
  let s_a = p_idx * 2
  let s_b = s_a + 1
  let ratio = self.last_px[s_a] / max_f64(0.01, self.last_px[s_b])
  let win = self.spread_win[p_idx]
  win.push_back(ratio)
  if win.length() > 30 {
    let _ = win.pop_front()
  }
  if win.length() < 18 {
    return
  }

  let n = win.length().to_double()
  let mut sum = 0.0
  for i = 0; i < win.length(); i = i + 1 {
    sum = sum + win[i]
  }
  let mean = sum / n
  let mut vsum = 0.0
  for i = 0; i < win.length(); i = i + 1 {
    let d = win[i] - mean
    vsum = vsum + d * d
  }
  let std = (vsum / n).sqrt()
  if std < 1.0e-7 {
    return
  }
  let z = (ratio - mean) / std
  let leg_notional = 14000.0
  let qty_a = max_f64(25.0, (leg_notional / self.last_px[s_a]).floor())
  let qty_b = max_f64(25.0, (leg_notional / self.last_px[s_b]).floor())

  let cur_dir = self.pair_dir[p_idx]
  if cur_dir == 0 && z > 1.55 {
    // Spread rich: short leg A, long leg B
    let _ = (cb.submit_order)(
      2,
      s_a,
      Sell,
      qty_a,
      Limit(self.last_px[s_a] * 0.9985),
      FOK,
      ts_us,
    )
    let _ = (cb.submit_order)(
      2,
      s_b,
      Buy,
      qty_b,
      Limit(self.last_px[s_b] * 1.0015),
      FOK,
      ts_us + 150L,
    )
    self.pair_dir[p_idx] = -1
  } else if cur_dir == 0 && z < -1.55 {
    // Spread cheap: long leg A, short leg B
    let _ = (cb.submit_order)(
      2,
      s_a,
      Buy,
      qty_a,
      Limit(self.last_px[s_a] * 1.0015),
      FOK,
      ts_us,
    )
    let _ = (cb.submit_order)(
      2,
      s_b,
      Sell,
      qty_b,
      Limit(self.last_px[s_b] * 0.9985),
      FOK,
      ts_us + 150L,
    )
    self.pair_dir[p_idx] = 1
  } else if cur_dir != 0 && abs_f64(z) < 0.28 {
    // Unwind both legs back to flat
    let pa = (cb.get_pos)(2, s_a)
    let pb = (cb.get_pos)(2, s_b)
    if abs_f64(pa) > 1.0 {
      let side_a = if pa > 0.0 { Sell } else { Buy }
      let _ = (cb.submit_order)(2, s_a, side_a, abs_f64(pa), Market, IOC, ts_us)
    }
    if abs_f64(pb) > 1.0 {
      let side_b = if pb > 0.0 { Sell } else { Buy }
      let _ = (cb.submit_order)(
        2,
        s_b,
        side_b,
        abs_f64(pb),
        Market,
        IOC,
        ts_us + 150L,
      )
    }
    self.pair_dir[p_idx] = 0
  }
}
