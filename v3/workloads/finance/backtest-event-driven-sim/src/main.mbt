// Benchmark Entrypoint: Event-Driven Multi-Strategy Trading Backtester on WasmGC

fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 31)
}

fn quant_f64(v : Double, scale : Double) -> UInt64 {
  (v * scale).round().to_int64().reinterpret_as_uint64()
}

pub fn benchmark() -> UInt64 {
  let engine = new_backtest_engine(0x4241434b54455354UL) // "BACKTEST"
  engine.run()

  // Sanity assertions ensuring rich realistic execution
  if engine.events_processed < 7000 ||
    engine.orders_submitted < 150 ||
    engine.exchange.total_fills < 100 ||
    engine.exchange.maker_fills == 0 ||
    engine.exchange.taker_fills == 0 {
    abort("expected rich event-driven multi-strategy order/fill activity")
  }

  let mut h : UInt64 = 0xcbf29ce484222325UL
  let buf = @buffer.Buffer(capacity=512)

  // Hash portfolio blotter entries
  let blotter = engine.portfolio.blotter
  for i = 0; i < blotter.length(); i = i + 1 {
    let e = blotter[i]
    h = mix64(h, e.exec_ts.reinterpret_as_uint64())
    h = mix64(
      h,
      (e.order_id.to_uint64() << 16) ^
      (e.strategy_id.to_uint64() << 8) ^
      e.sym.to_uint64(),
    )
    let side_bits = match e.side {
      Buy => 1UL
      Sell => 2UL
    }
    let maker_bits = if e.is_maker { 4UL } else { 0UL }
    h = mix64(h, side_bits | maker_bits)
    h = mix64(h, quant_f64(e.qty, 100.0))
    h = mix64(h, quant_f64(e.price, 10000.0))
    h = mix64(h, quant_f64(e.fee, 10000.0))
    h = mix64(h, quant_f64(e.slippage, 10000.0))
    h = mix64(h, quant_f64(e.realized_delta, 1000.0))
  }

  // Hash equity curve & risk metrics
  let (eq, gross_exp, unreal) = engine.portfolio.mark_to_market()
  let (sharpe, sortino, ret_bps) = engine.portfolio.compute_metrics()
  for i = 0; i < engine.portfolio.equity_curve.length(); i = i + 1 {
    let qeq = quant_f64(engine.portfolio.equity_curve[i], 100.0)
    h = mix64(h, qeq)
    buf.write_int64_le(qeq.reinterpret_as_int64())
  }

  h = mix64(h, quant_f64(eq, 100.0))
  h = mix64(h, quant_f64(gross_exp, 100.0))
  h = mix64(h, quant_f64(unreal, 100.0))
  h = mix64(h, quant_f64(sharpe, 1000.0))
  h = mix64(h, quant_f64(sortino, 1000.0))
  h = mix64(h, quant_f64(ret_bps, 100.0))
  h = mix64(h, quant_f64(engine.portfolio.max_drawdown, 100000.0))
  h = mix64(h, quant_f64(engine.portfolio.total_fees, 1000.0))
  h = mix64(h, quant_f64(engine.portfolio.total_slippage, 1000.0))
  h = mix64(h, engine.events_processed.to_uint64())
  h = mix64(h, engine.orders_submitted.to_uint64())
  h = mix64(h, engine.exchange.maker_fills.to_uint64())
  h = mix64(h, engine.exchange.taker_fills.to_uint64())
  h = mix64(h, engine.exchange.canceled_orders.to_uint64())
  h = mix64(h, engine.exchange.total_latency_us.reinterpret_as_uint64())
  h = mix64(h, engine.portfolio.risk_rejections.to_uint64())

  let bytes = buf.to_bytes()
  for i = 0; i < bytes.length(); i = i + 1 {
    h = mix64(h, bytes[i].to_uint64())
  }
  h
}
