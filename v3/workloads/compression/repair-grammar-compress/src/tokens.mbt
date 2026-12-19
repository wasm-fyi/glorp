// ============================================================================
// WasmGC Doubly-Linked Token List & Digram Occurrence Chain
// ============================================================================

priv struct TokenNode {
  mut sym : Int
  mut prev : TokenNode?
  mut next : TokenNode?
  mut hp_prev : TokenNode?
  mut hp_next : TokenNode?
  mut pair_key : Int64
}

fn TokenNode::new(sym : Int) -> TokenNode {
  {
    sym,
    prev: None,
    next: None,
    hp_prev: None,
    hp_next: None,
    pair_key: -1L,
  }
}

fn make_pair_key(a : Int, b : Int) -> Int64 {
  (a.to_int64() << 32) | (b.to_int64() & 0xffffffffL)
}

priv struct PairRecord {
  key : Int64
  left : Int
  right : Int
  mut count : Int
  mut first_occ : TokenNode?
  mut pq_prev : PairRecord?
  mut pq_next : PairRecord?
  mut pq_bucket : Int
}

fn PairRecord::new(key : Int64, left : Int, right : Int) -> PairRecord {
  {
    key,
    left,
    right,
    count: 0,
    first_occ: None,
    pq_prev: None,
    pq_next: None,
    pq_bucket: -1,
  }
}
