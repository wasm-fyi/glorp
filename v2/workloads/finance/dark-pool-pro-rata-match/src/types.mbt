pub struct DarkOrder {
  order_id : Int
  symbol_id : Int
  is_buy : Bool
  mut qty : Int
  min_qty : Int
  limit_ticks : Int
  tier : Int // 0 = Institutional Block, 1 = Agency, 2 = Principal
  ts_seq : Int
  mut filled : Int
}

pub struct SymbolBook {
  symbol_id : Int
  mut mid_ticks : Int
  bids : Array[DarkOrder]
  asks : Array[DarkOrder]
}

pub struct CrossResult {
  matched_vol : Int
  fill_count : Int
  pruned_meq : Int
  valid : Bool
}

pub fn new_symbol_book(symbol_id : Int, mid_ticks : Int) -> SymbolBook {
  { symbol_id, mid_ticks, bids: [], asks: [] }
}
