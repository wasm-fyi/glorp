// Simulated Matching Engine with Latency Queues, Almgren-Chriss Slippage & Maker/Taker Fees

pub struct SymbolBook {
  mut bid : Double
  mut ask : Double
  mut bid_size : Double
  mut ask_size : Double
  mut last_close : Double
  mut adv_ema : Double
  mut vol_ema : Double
  resting : Array[RestingOrder]
}

pub struct ExchangeSim {
  books : Array[SymbolBook]
  mut total_orders_received : Int
  mut total_fills : Int
  mut maker_fills : Int
  mut taker_fills : Int
  mut canceled_orders : Int
  mut rejected_fok : Int
  mut total_latency_us : Int64
}

pub fn new_exchange_sim(initial_prices : Array[Double]) -> ExchangeSim {
  let books : Array[SymbolBook] = []
  for i = 0; i < initial_prices.length(); i = i + 1 {
    let p = initial_prices[i]
    books.push({
      bid: p * 0.9998,
      ask: p * 1.0002,
      bid_size: 400.0,
      ask_size: 400.0,
      last_close: p,
      adv_ema: 20000.0,
      vol_ema: 0.0022,
      resting: [],
    })
  }
  {
    books,
    total_orders_received: 0,
    total_fills: 0,
    maker_fills: 0,
    taker_fills: 0,
    canceled_orders: 0,
    rejected_fok: 0,
    total_latency_us: 0L,
  }
}

// Deterministic wire + gateway latency model (microseconds)
pub fn wire_latency_us(sym : Int, order_id : Int) -> Int64 {
  let base = 420L + sym.to_int64() * 55L
  let jitter = ((order_id * 131 + sym * 37) % 380).to_int64()
  base + jitter
}

pub fn fill_return_latency_us(sym : Int, order_id : Int) -> Int64 {
  let base = 310L + sym.to_int64() * 40L
  let jitter = ((order_id * 89 + sym * 53) % 240).to_int64()
  base + jitter
}

// Fee model: maker rebate -0.8 bps, taker fee +2.5 bps, sell regulatory fee +0.2 bps
fn compute_fee(
  side : Side,
  qty : Double,
  price : Double,
  is_maker : Bool,
) -> Double {
  let notional = qty * price
  let base_rate = if is_maker { -0.00008 } else { 0.00025 }
  let reg_rate = match side {
    Sell => 0.00002
    Buy => 0.0
  }
  notional * (base_rate + reg_rate)
}

// Almgren-Chriss temporary + permanent square-root market impact slippage
fn compute_taker_exec(
  book : SymbolBook,
  side : Side,
  qty : Double,
) -> (Double, Double) {
  let mid = 0.5 * (book.bid + book.ask)
  let top_price = match side {
    Buy => book.ask
    Sell => book.bid
  }
  let top_depth = match side {
    Buy => max_f64(25.0, book.ask_size)
    Sell => max_f64(25.0, book.bid_size)
  }
  let participation = min_f64(0.35, qty / max_f64(1000.0, book.adv_ema))
  let depth_pressure = if qty > top_depth {
    (qty - top_depth) / top_depth * 0.00035
  } else {
    0.0
  }
  let impact_frac = 0.28 * book.vol_ema * participation.sqrt() + depth_pressure
  let exec_price = match side {
    Buy => top_price * (1.0 + impact_frac)
    Sell => max_f64(0.01, top_price * (1.0 - impact_frac))
  }
  let slip_per_share = abs_f64(exec_price - mid)
  (exec_price, slip_per_share * qty)
}

pub fn ExchangeSim::on_quote(
  self : ExchangeSim,
  q : QuoteData,
  ts_us : Int64,
  emit_fill : (FillReport, Int64) -> Unit,
) -> Unit {
  let book = self.books[q.sym]
  let old_mid = 0.5 * (book.bid + book.ask)
  book.bid = q.bid
  book.ask = q.ask
  book.bid_size = q.bid_size
  book.ask_size = q.ask_size
  let new_mid = 0.5 * (q.bid + q.ask)
  if old_mid > 0.0 {
    let abs_ret = abs_f64(new_mid - old_mid) / old_mid
    book.vol_ema = book.vol_ema * 0.92 + abs_ret * 0.08
  }

  // Match resting orders against updated L1 quote
  let mut active_count = 0
  for i = 0; i < book.resting.length(); i = i + 1 {
    let ord = book.resting[i]
    if !ord.active || ord.remaining_qty <= 0.0 {
      continue
    }
    // Check stop trigger first if StopLimit
    if ord.stop_price > 0.0 {
      let triggered = match ord.side {
        Buy => q.ask >= ord.stop_price
        Sell => q.bid <= ord.stop_price
      }
      if !triggered {
        active_count = active_count + 1
        continue
      }
      ord.stop_price = 0.0
    }

    let marketable = match ord.side {
      Buy => q.ask <= ord.limit_price
      Sell => q.bid >= ord.limit_price
    }
    if marketable {
      let avail = match ord.side {
        Buy => q.ask_size
        Sell => q.bid_size
      }
      let fill_qty = min_f64(ord.remaining_qty, max_f64(10.0, avail * 0.65))
      // Passive resting order gets filled at its limit price (maker)
      let fill_price = ord.limit_price
      let fee = compute_fee(ord.side, fill_qty, fill_price, true)
      let mid = 0.5 * (q.bid + q.ask)
      let slip = abs_f64(fill_price - mid) * fill_qty * 0.25
      ord.remaining_qty = ord.remaining_qty - fill_qty
      if ord.remaining_qty <= 0.01 {
        ord.active = false
      } else {
        active_count = active_count + 1
      }
      self.total_fills = self.total_fills + 1
      self.maker_fills = self.maker_fills + 1
      let ret_lat = fill_return_latency_us(ord.sym, ord.order_id)
      self.total_latency_us = self.total_latency_us + ret_lat
      emit_fill(
        {
          order_id: ord.order_id,
          strategy_id: ord.strategy_id,
          sym: ord.sym,
          side: ord.side,
          fill_qty,
          fill_price,
          fee,
          slippage_cost: slip,
          is_maker: true,
          exec_ts: ts_us,
        },
        ts_us + ret_lat,
      )
    } else {
      active_count = active_count + 1
    }
  }

  // Compact resting book periodically to keep GC pressure realistic & clean
  if book.resting.length() > 32 && active_count * 2 < book.resting.length() {
    let compacted : Array[RestingOrder] = []
    for i = 0; i < book.resting.length(); i = i + 1 {
      let o = book.resting[i]
      if o.active && o.remaining_qty > 0.01 {
        compacted.push(o)
      }
    }
    book.resting.clear()
    for i = 0; i < compacted.length(); i = i + 1 {
      book.resting.push(compacted[i])
    }
  }
}

pub fn ExchangeSim::on_bar(
  self : ExchangeSim,
  bar : BarData,
  ts_us : Int64,
  emit_fill : (FillReport, Int64) -> Unit,
) -> Unit {
  let book = self.books[bar.sym]
  book.last_close = bar.close
  book.adv_ema = book.adv_ema * 0.90 + bar.volume * 0.10

  // Also check if bar high/low swept any resting limit orders
  for i = 0; i < book.resting.length(); i = i + 1 {
    let ord = book.resting[i]
    if !ord.active || ord.remaining_qty <= 0.0 || ord.stop_price > 0.0 {
      continue
    }
    let swept = match ord.side {
      Buy => bar.low < ord.limit_price * 0.9997
      Sell => bar.high > ord.limit_price * 1.0003
    }
    if swept {
      let fill_qty = ord.remaining_qty
      let fill_price = ord.limit_price
      let fee = compute_fee(ord.side, fill_qty, fill_price, true)
      ord.remaining_qty = 0.0
      ord.active = false
      self.total_fills = self.total_fills + 1
      self.maker_fills = self.maker_fills + 1
      let ret_lat = fill_return_latency_us(ord.sym, ord.order_id)
      self.total_latency_us = self.total_latency_us + ret_lat
      emit_fill(
        {
          order_id: ord.order_id,
          strategy_id: ord.strategy_id,
          sym: ord.sym,
          side: ord.side,
          fill_qty,
          fill_price,
          fee,
          slippage_cost: 0.0,
          is_maker: true,
          exec_ts: ts_us,
        },
        ts_us + ret_lat,
      )
    }
  }
}

pub fn ExchangeSim::on_order_submit(
  self : ExchangeSim,
  req : OrderRequest,
  arrival_ts : Int64,
  emit_fill : (FillReport, Int64) -> Unit,
  emit_ack : (Int, Int, Int64) -> Unit,
) -> Unit {
  self.total_orders_received = self.total_orders_received + 1
  self.total_latency_us = self.total_latency_us + (arrival_ts - req.submit_ts)
  let book = self.books[req.sym]

  match req.order_type {
    Market => {
      let (exec_p, slip) = compute_taker_exec(book, req.side, req.qty)
      let fee = compute_fee(req.side, req.qty, exec_p, false)
      self.total_fills = self.total_fills + 1
      self.taker_fills = self.taker_fills + 1
      let ret_lat = fill_return_latency_us(req.sym, req.order_id)
      self.total_latency_us = self.total_latency_us + ret_lat
      emit_fill(
        {
          order_id: req.order_id,
          strategy_id: req.strategy_id,
          sym: req.sym,
          side: req.side,
          fill_qty: req.qty,
          fill_price: exec_p,
          fee,
          slippage_cost: slip,
          is_maker: false,
          exec_ts: arrival_ts,
        },
        arrival_ts + ret_lat,
      )
    }
    Limit(lim_p) => {
      let crosses = match req.side {
        Buy => lim_p >= book.ask
        Sell => lim_p <= book.bid
      }
      if crosses {
        let avail = match req.side {
          Buy => book.ask_size
          Sell => book.bid_size
        }
        if req.tif == FOK && req.qty > avail {
          self.rejected_fok = self.rejected_fok + 1
          return
        }
        let fill_qty = if req.tif == IOC {
          min_f64(req.qty, max_f64(15.0, avail))
        } else {
          req.qty
        }
        let (exec_p, slip) = compute_taker_exec(book, req.side, fill_qty)
        let clamped_p = match req.side {
          Buy => min_f64(lim_p, exec_p)
          Sell => max_f64(lim_p, exec_p)
        }
        let fee = compute_fee(req.side, fill_qty, clamped_p, false)
        self.total_fills = self.total_fills + 1
        self.taker_fills = self.taker_fills + 1
        let ret_lat = fill_return_latency_us(req.sym, req.order_id)
        self.total_latency_us = self.total_latency_us + ret_lat
        emit_fill(
          {
            order_id: req.order_id,
            strategy_id: req.strategy_id,
            sym: req.sym,
            side: req.side,
            fill_qty,
            fill_price: clamped_p,
            fee,
            slippage_cost: slip,
            is_maker: false,
            exec_ts: arrival_ts,
          },
          arrival_ts + ret_lat,
        )
      } else if req.tif == GTC {
        book.resting.push({
          order_id: req.order_id,
          strategy_id: req.strategy_id,
          sym: req.sym,
          side: req.side,
          remaining_qty: req.qty,
          limit_price: lim_p,
          stop_price: 0.0,
          arrival_ts,
          active: true,
        })
        emit_ack(req.order_id, req.sym, arrival_ts + 120L)
      } else {
        // IOC/FOK non-marketable expires immediately
        self.canceled_orders = self.canceled_orders + 1
      }
    }
    StopLimit(stop_p, lim_p) => {
      book.resting.push({
        order_id: req.order_id,
        strategy_id: req.strategy_id,
        sym: req.sym,
        side: req.side,
        remaining_qty: req.qty,
        limit_price: lim_p,
        stop_price: stop_p,
        arrival_ts,
        active: true,
      })
      emit_ack(req.order_id, req.sym, arrival_ts + 150L)
    }
  }
}

pub fn ExchangeSim::on_cancel(
  self : ExchangeSim,
  order_id : Int,
  sym : Int,
) -> Unit {
  let book = self.books[sym]
  for i = 0; i < book.resting.length(); i = i + 1 {
    let o = book.resting[i]
    if o.order_id == order_id && o.active {
      o.active = false
      self.canceled_orders = self.canceled_orders + 1
      break
    }
  }
}
