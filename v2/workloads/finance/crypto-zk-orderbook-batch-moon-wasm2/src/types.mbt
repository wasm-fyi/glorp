pub enum Side {
  Buy
  Sell
} derive(Eq)

pub enum OrderKind {
  Limit
  FillOrKill
  AmmSlice
} derive(Eq)

pub struct Order {
  id : Int
  trader : Int
  base_asset : Int
  quote_asset : Int
  side : Side
  kind : OrderKind
  limit_price : Int64 // scaled by PRICE_SCALE = 1_000_000
  amount_base : Int64 // in 1e-4 base units
  fee_bps : Int64
}

pub struct AmmPool {
  pair_id : Int
  base_asset : Int
  quote_asset : Int
  mut reserve_base : @bigint.BigInt
  mut reserve_quote : @bigint.BigInt
  fee_bps : Int64
}

pub struct FillRecord {
  order_id : Int
  trader : Int
  side : Side
  filled_base : Int64
  quote_paid_or_rcvd : @bigint.BigInt
  fee_quote : @bigint.BigInt
}

pub struct ClearingOutcome {
  clearing_price : Int64
  matched_volume : Int64
  imbalance : Int64
  fills : Array[FillRecord]
  rejected_fok : Int
}

pub let num_assets : Int = 6
pub let num_traders : Int = 48
pub let price_scale : Int64 = 1_000_000L

pub struct Ledger {
  balances : @hashmap.HashMap[Int, Array[@bigint.BigInt]]
  vault : Array[@bigint.BigInt]
}

pub fn Ledger::new() -> Ledger {
  let balances : @hashmap.HashMap[Int, Array[@bigint.BigInt]] = @hashmap.new()
  for t = 0; t < num_traders; t = t + 1 {
    let row : Array[@bigint.BigInt] = Array::make(num_assets, @bigint.BigInt::from_int(0))
    for a = 0; a < num_assets; a = a + 1 {
      // Seed generous exact BigInt balances (10^14 units)
      let base_amt = 10_000_000_000L + ((t * 7919 + a * 104729) % 5_000_000).to_int64() * 1000L
      row[a] = @bigint.BigInt::from_int64(base_amt)
    }
    balances[t] = row
  }
  let vault = Array::make(num_assets, @bigint.BigInt::from_int(0))
  { balances, vault }
}

pub fn Ledger::total_supply(self : Ledger, pools : Array[AmmPool]) -> Array[@bigint.BigInt] {
  let totals = Array::make(num_assets, @bigint.BigInt::from_int(0))
  for t = 0; t < num_traders; t = t + 1 {
    match self.balances.get(t) {
      Some(row) => {
        for a = 0; a < num_assets; a = a + 1 {
          totals[a] = totals[a] + row[a]
        }
      }
      None => ()
    }
  }
  for a = 0; a < num_assets; a = a + 1 {
    totals[a] = totals[a] + self.vault[a]
  }
  for i = 0; i < pools.length(); i = i + 1 {
    let p = pools[i]
    totals[p.base_asset] = totals[p.base_asset] + p.reserve_base
    totals[p.quote_asset] = totals[p.quote_asset] + p.reserve_quote
  }
  totals
}
