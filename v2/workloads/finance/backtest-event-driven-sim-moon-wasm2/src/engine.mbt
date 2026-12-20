// Event-Driven Backtest Kernel draining the WasmGC Pairing-Heap PriorityQueue

pub struct BacktestEngine {
  queue : @priority_queue.PriorityQueue[SimEvent]
  exchange : ExchangeSim
  portfolio : Portfolio
  momentum : MomentumState
  mean_rev : MeanRevState
  pairs_arb : PairsArbState
  mut next_seq : Int
  mut next_order_id : Int
  mut events_processed : Int
  mut orders_submitted : Int
  mut acks_processed : Int
  mut audits_processed : Int
}

pub fn new_backtest_engine(seed : UInt64) -> BacktestEngine {
  let rng = new_rng(seed)
  let seeded = seed_market_events(rng)
  let exchange = new_exchange_sim(seeded.initial_prices)
  let portfolio = new_portfolio(250_000.0, seeded.initial_prices)
  let momentum = new_momentum_state(seeded.initial_prices)
  let mean_rev = new_mean_rev_state()
  let pairs_arb = new_pairs_arb_state(seeded.initial_prices)
  {
    queue: seeded.queue,
    exchange,
    portfolio,
    momentum,
    mean_rev,
    pairs_arb,
    next_seq: seeded.next_seq,
    next_order_id: 1000,
    events_processed: 0,
    orders_submitted: 0,
    acks_processed: 0,
    audits_processed: 0,
  }
}

fn BacktestEngine::push_event(
  self : BacktestEngine,
  ts_us : Int64,
  payload : EventPayload,
) -> Unit {
  let seq = self.next_seq
  self.next_seq = seq + 1
  self.queue.push({ ts_us, seq, payload })
}

pub fn BacktestEngine::run(self : BacktestEngine) -> Unit {
  // Typed function references wired into strategies and exchange simulator
  let emit_fill : (FillReport, Int64) -> Unit = fn(fill, deliver_ts) {
    self.push_event(deliver_ts, FillEvent(fill))
  }
  let emit_ack : (Int, Int, Int64) -> Unit = fn(oid, sym, ack_ts) {
    self.push_event(ack_ts, OrderAck(oid, sym, ack_ts))
  }
  let cb : StrategyCallbacks = {
    submit_order: fn(strategy_id, sym, side, qty, order_type, tif, now_ts) {
      if qty <= 0.0 {
        return 0
      }
      let oid = self.next_order_id
      self.next_order_id = oid + 1
      let req : OrderRequest = {
        order_id: oid,
        strategy_id,
        sym,
        side,
        qty,
        order_type,
        tif,
        submit_ts: now_ts,
      }
      if !self.portfolio.approve_order(req) {
        return 0
      }
      self.orders_submitted = self.orders_submitted + 1
      let arr_ts = now_ts + wire_latency_us(sym, oid)
      self.push_event(arr_ts, OrderSubmit(req))
      oid
    },
    cancel_order: fn(oid, sym, cancel_ts) {
      let arr_ts = cancel_ts + wire_latency_us(sym, oid)
      self.push_event(arr_ts, OrderCancel(oid, sym))
    },
    get_pos: fn(strategy_id, sym) {
      self.portfolio.get_position_qty(strategy_id, sym)
    },
  }

  // Dispatch handlers table via typed function references
  let bar_handlers : Array[(BarData, Int64, StrategyCallbacks) -> Unit] = [
    fn(b, ts, c) { self.momentum.on_bar(b, ts, c) },
    fn(b, ts, c) { self.pairs_arb.on_bar(b, ts, c) },
  ]

  // Drain priority queue in strict chronological order
  while self.queue.pop() is Some(ev) {
    self.events_processed = self.events_processed + 1
    match ev.payload {
      QuoteTick(q) => {
        let mid = 0.5 * (q.bid + q.ask)
        self.portfolio.update_mark(q.sym, mid)
        self.exchange.on_quote(q, ev.ts_us, emit_fill)
        self.mean_rev.on_quote(q, ev.ts_us, cb)
      }
      MarketBar(bar) => {
        self.portfolio.update_mark(bar.sym, bar.close)
        self.exchange.on_bar(bar, ev.ts_us, emit_fill)
        for i = 0; i < bar_handlers.length(); i = i + 1 {
          (bar_handlers[i])(bar, ev.ts_us, cb)
        }
      }
      OrderSubmit(req) =>
        self.exchange.on_order_submit(req, ev.ts_us, emit_fill, emit_ack)
      OrderAck(_, _, _) => self.acks_processed = self.acks_processed + 1
      OrderCancel(oid, sym) => self.exchange.on_cancel(oid, sym)
      FillEvent(fill) => {
        self.portfolio.on_fill(fill)
        self.mean_rev.on_fill(fill)
      }
      RiskAudit(_) => {
        let _ = self.portfolio.record_risk_audit()
        self.audits_processed = self.audits_processed + 1
      }
    }
  }
  let _ = self.portfolio.record_risk_audit()
}
