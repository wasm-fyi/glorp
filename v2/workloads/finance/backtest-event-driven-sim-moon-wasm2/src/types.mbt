// Core Event-Driven Backtester Types & WasmGC Discriminated Unions

#derive(Eq)
pub enum Side {
  Buy
  Sell
}

pub enum OrderType {
  Market
  Limit(Double)
  StopLimit(Double, Double) // (stop_trigger, limit_price)
}

#derive(Eq)
pub enum TimeInForce {
  GTC
  IOC
  FOK
}

pub struct BarData {
  sym : Int
  bar_idx : Int
  open : Double
  high : Double
  low : Double
  close : Double
  volume : Double
  vwap : Double
}

pub struct QuoteData {
  sym : Int
  bid : Double
  ask : Double
  bid_size : Double
  ask_size : Double
}

pub struct OrderRequest {
  order_id : Int
  strategy_id : Int
  sym : Int
  side : Side
  qty : Double
  order_type : OrderType
  tif : TimeInForce
  submit_ts : Int64
}

pub struct FillReport {
  order_id : Int
  strategy_id : Int
  sym : Int
  side : Side
  fill_qty : Double
  fill_price : Double
  fee : Double
  slippage_cost : Double
  is_maker : Bool
  exec_ts : Int64
}

pub enum EventPayload {
  MarketBar(BarData)
  QuoteTick(QuoteData)
  OrderSubmit(OrderRequest)
  OrderAck(Int, Int, Int64) // (order_id, sym, ack_ts)
  OrderCancel(Int, Int) // (order_id, sym)
  FillEvent(FillReport)
  RiskAudit(Int64)
}

pub struct SimEvent {
  ts_us : Int64
  seq : Int
  payload : EventPayload
}

pub impl Eq for SimEvent with equal(self : SimEvent, other : SimEvent) -> Bool {
  self.ts_us == other.ts_us && self.seq == other.seq
}

// Reversed Compare so @priority_queue.PriorityQueue (max-heap) pops earliest (ts_us, seq) first
pub impl Compare for SimEvent with compare(
  self : SimEvent,
  other : SimEvent,
) -> Int {
  if self.ts_us < other.ts_us {
    1
  } else if self.ts_us > other.ts_us {
    -1
  } else if self.seq < other.seq {
    1
  } else if self.seq > other.seq {
    -1
  } else {
    0
  }
}

pub struct RestingOrder {
  order_id : Int
  strategy_id : Int
  sym : Int
  side : Side
  mut remaining_qty : Double
  limit_price : Double
  mut stop_price : Double // <= 0.0 once triggered or plain Limit
  arrival_ts : Int64
  mut active : Bool
}

#derive(Eq, Hash)
pub struct PosKey {
  strategy_id : Int
  sym : Int
}

pub struct Position {
  mut qty : Double
  mut avg_entry : Double
  mut realized_pnl : Double
  mut fees_paid : Double
  mut slippage_paid : Double
  mut trades : Int
  mut turnover : Double
}

pub fn new_position() -> Position {
  {
    qty: 0.0,
    avg_entry: 0.0,
    realized_pnl: 0.0,
    fees_paid: 0.0,
    slippage_paid: 0.0,
    trades: 0,
    turnover: 0.0,
  }
}

pub struct BlotterEntry {
  exec_ts : Int64
  order_id : Int
  strategy_id : Int
  sym : Int
  side : Side
  qty : Double
  price : Double
  fee : Double
  slippage : Double
  is_maker : Bool
  realized_delta : Double
}

pub struct Rng {
  mut state : UInt64
}

pub fn new_rng(seed : UInt64) -> Rng {
  { state: if seed == 0UL { 0x9e3779b97f4a7c15UL } else { seed } }
}

pub fn Rng::next_u64(self : Rng) -> UInt64 {
  let mut x = self.state
  x = x ^ (x >> 12)
  x = x ^ (x << 25)
  x = x ^ (x >> 27)
  self.state = x
  x * 2685821657736338717UL
}

// Uniform in (0, 1)
pub fn Rng::next_f64(self : Rng) -> Double {
  let u = (self.next_u64() >> 11).to_double() / 9007199254740992.0
  if u < 1.0e-9 {
    1.0e-9
  } else if u > 0.999999999 {
    0.999999999
  } else {
    u
  }
}

// Irwin-Hall approximate standard normal (sum of 12 uniforms - 6): pure IEEE-754, fast & exact
pub fn Rng::next_normal(self : Rng) -> Double {
  let mut sum = 0.0
  for i = 0; i < 12; i = i + 1 {
    sum = sum + self.next_f64()
  }
  sum - 6.0
}

pub fn abs_f64(x : Double) -> Double {
  if x < 0.0 {
    -x
  } else {
    x
  }
}

pub fn min_f64(a : Double, b : Double) -> Double {
  if a < b {
    a
  } else {
    b
  }
}

pub fn max_f64(a : Double, b : Double) -> Double {
  if a > b {
    a
  } else {
    b
  }
}
