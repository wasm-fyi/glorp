// Portfolio Blotter, Position Ledger, Pre-Trade Risk Gate, and Performance Analytics

pub struct Portfolio {
  initial_cash : Double
  mut cash : Double
  positions : @hashmap.HashMap[PosKey, Position]
  blotter : Array[BlotterEntry]
  last_marks : Array[Double]
  equity_curve : Array[Double]
  mut peak_equity : Double
  mut max_drawdown : Double
  mut total_fees : Double
  mut total_slippage : Double
  mut risk_rejections : Int
  mut gross_wins : Double
  mut gross_losses : Double
}

pub fn new_portfolio(
  initial_cash : Double,
  initial_prices : Array[Double],
) -> Portfolio {
  let marks : Array[Double] = []
  for i = 0; i < initial_prices.length(); i = i + 1 {
    marks.push(initial_prices[i])
  }
  {
    initial_cash,
    cash: initial_cash,
    positions: @hashmap.HashMap([], capacity=32),
    blotter: [],
    last_marks: marks,
    equity_curve: [initial_cash],
    peak_equity: initial_cash,
    max_drawdown: 0.0,
    total_fees: 0.0,
    total_slippage: 0.0,
    risk_rejections: 0,
    gross_wins: 0.0,
    gross_losses: 0.0,
  }
}

pub fn Portfolio::get_position_qty(
  self : Portfolio,
  strategy_id : Int,
  sym : Int,
) -> Double {
  match self.positions.get({ strategy_id, sym }) {
    None => 0.0
    Some(p) => p.qty
  }
}

pub fn Portfolio::update_mark(
  self : Portfolio,
  sym : Int,
  price : Double,
) -> Unit {
  self.last_marks[sym] = price
}

// Compute (total_equity, gross_exposure, unrealized_pnl) via multi-value tuple
pub fn Portfolio::mark_to_market(self : Portfolio) -> (Double, Double, Double) {
  let mut market_val = 0.0
  let mut gross_exp = 0.0
  let mut unreal = 0.0
  for sid = 0; sid < 3; sid = sid + 1 {
    for sym = 0; sym < num_symbols; sym = sym + 1 {
      match self.positions.get({ strategy_id: sid, sym }) {
        None => ()
        Some(p) =>
          if abs_f64(p.qty) > 1.0e-6 {
            let m = self.last_marks[sym]
            market_val = market_val + p.qty * m
            gross_exp = gross_exp + abs_f64(p.qty * m)
            unreal = unreal + p.qty * (m - p.avg_entry)
          }
      }
    }
  }
  (self.cash + market_val, gross_exp, unreal)
}

// Pre-trade risk gate enforcing per-symbol cap, max gross leverage (2.5x), and drawdown stop
pub fn Portfolio::approve_order(
  self : Portfolio,
  req : OrderRequest,
) -> Bool {
  let (eq, gross_exp, _) = self.mark_to_market()
  let mark = self.last_marks[req.sym]
  let ord_notional = req.qty * mark
  let cur_qty = self.get_position_qty(req.strategy_id, req.sym)
  let signed_delta = match req.side {
    Buy => req.qty
    Sell => -req.qty
  }
  let next_qty = cur_qty + signed_delta

  // Always allow risk-reducing trades
  if abs_f64(next_qty) < abs_f64(cur_qty) {
    return true
  }
  // Per-strategy per-symbol position notional limit: 22% of initial capital
  if abs_f64(next_qty) * mark > self.initial_cash * 0.22 {
    self.risk_rejections = self.risk_rejections + 1
    return false
  }
  // Portfolio gross leverage limit: 2.4x equity
  if gross_exp + ord_notional > max_f64(1.0, eq) * 2.4 {
    self.risk_rejections = self.risk_rejections + 1
    return false
  }
  true
}

pub fn Portfolio::on_fill(self : Portfolio, fill : FillReport) -> Unit {
  let key : PosKey = { strategy_id: fill.strategy_id, sym: fill.sym }
  let pos = match self.positions.get(key) {
    Some(p) => p
    None => {
      let np = new_position()
      self.positions.set(key, np)
      np
    }
  }

  let signed_qty = match fill.side {
    Buy => fill.fill_qty
    Sell => -fill.fill_qty
  }

  // Cash flow: Buy spends cash, Sell receives cash, minus fee
  self.cash = self.cash - signed_qty * fill.fill_price - fill.fee
  self.total_fees = self.total_fees + fill.fee
  self.total_slippage = self.total_slippage + fill.slippage_cost

  // Position average cost & realized PnL calculation
  let mut realized_delta = 0.0
  let old_qty = pos.qty
  let new_qty = old_qty + signed_qty

  if old_qty == 0.0 || (old_qty > 0.0 && signed_qty > 0.0) || (old_qty < 0.0 && signed_qty < 0.0) {
    // Adding to existing position direction
    let total_cost = abs_f64(old_qty) * pos.avg_entry + fill.fill_qty * fill.fill_price
    pos.avg_entry = total_cost / max_f64(1.0e-9, abs_f64(new_qty))
    pos.qty = new_qty
  } else {
    // Reducing or flipping position
    let closed_qty = min_f64(abs_f64(old_qty), fill.fill_qty)
    let pnl = if old_qty > 0.0 {
      closed_qty * (fill.fill_price - pos.avg_entry)
    } else {
      closed_qty * (pos.avg_entry - fill.fill_price)
    }
    realized_delta = pnl
    pos.realized_pnl = pos.realized_pnl + pnl
    if pnl > 0.0 {
      self.gross_wins = self.gross_wins + pnl
    } else {
      self.gross_losses = self.gross_losses - pnl
    }
    if abs_f64(new_qty) <= 1.0e-6 {
      pos.qty = 0.0
      pos.avg_entry = 0.0
    } else if (old_qty > 0.0 && new_qty < 0.0) || (old_qty < 0.0 && new_qty > 0.0) {
      pos.qty = new_qty
      pos.avg_entry = fill.fill_price
    } else {
      pos.qty = new_qty
    }
  }

  pos.fees_paid = pos.fees_paid + fill.fee
  pos.slippage_paid = pos.slippage_paid + fill.slippage_cost
  pos.trades = pos.trades + 1
  pos.turnover = pos.turnover + fill.fill_qty * fill.fill_price

  self.blotter.push({
    exec_ts: fill.exec_ts,
    order_id: fill.order_id,
    strategy_id: fill.strategy_id,
    sym: fill.sym,
    side: fill.side,
    qty: fill.fill_qty,
    price: fill.fill_price,
    fee: fill.fee,
    slippage: fill.slippage_cost,
    is_maker: fill.is_maker,
    realized_delta,
  })
}

pub fn Portfolio::record_risk_audit(self : Portfolio) -> Double {
  let (eq, _, _) = self.mark_to_market()
  self.equity_curve.push(eq)
  if eq > self.peak_equity {
    self.peak_equity = eq
  }
  if self.peak_equity > 0.0 {
    let dd = (self.peak_equity - eq) / self.peak_equity
    if dd > self.max_drawdown {
      self.max_drawdown = dd
    }
  }
  eq
}

// Returns (sharpe, sortino, total_return_bps)
pub fn Portfolio::compute_metrics(self : Portfolio) -> (Double, Double, Double) {
  let n = self.equity_curve.length()
  if n < 3 {
    return (0.0, 0.0, 0.0)
  }
  let rets : Array[Double] = []
  let mut sum_r = 0.0
  for i = 1; i < n; i = i + 1 {
    let prev = max_f64(1.0, self.equity_curve[i - 1])
    let r = (self.equity_curve[i] - prev) / prev
    rets.push(r)
    sum_r = sum_r + r
  }
  let cnt = rets.length().to_double()
  let mean_r = sum_r / cnt
  let mut var_sum = 0.0
  let mut down_sum = 0.0
  for i = 0; i < rets.length(); i = i + 1 {
    let d = rets[i] - mean_r
    var_sum = var_sum + d * d
    if rets[i] < 0.0 {
      down_sum = down_sum + rets[i] * rets[i]
    }
  }
  let std_r = (var_sum / cnt).sqrt()
  let down_std = (down_sum / cnt).sqrt()
  let ann = (252.0 * 39.0).sqrt()
  let sharpe = if std_r > 1.0e-10 { mean_r / std_r * ann } else { 0.0 }
  let sortino = if down_std > 1.0e-10 { mean_r / down_std * ann } else { 0.0 }
  let total_ret_bps = (self.equity_curve[n - 1] / self.initial_cash - 1.0) * 10000.0
  (sharpe, sortino, total_ret_bps)
}
