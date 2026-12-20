fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

fn splitmix64(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + 0x9E3779B97F4A7C15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

pub fn benchmark() -> UInt64 {
  let num_symbols = 24
  let books : @hashmap.HashMap[Int, SymbolBook] = @hashmap.new()
  let rng : Ref[UInt64] = { val: 0x243F6A8885A308D3UL }

  for s = 0; s < num_symbols; s = s + 1 {
    let base_mid = 10000 + s * 450
    books[s] = new_symbol_book(s, base_mid)
  }

  let mut h = 14695981039346656037UL
  let mut next_oid = 1
  let mut seq = 1
  let mut total_matched : Int64 = 0L

  // 25 crossing waves: arrive new institutional/agency orders, move NBBO midpoint, run MEQ + pro-rata cross
  for wave = 0; wave < 25; wave = wave + 1 {
    for _k = 0; _k < 120; _k = _k + 1 {
      let u0 = splitmix64(rng)
      let u1 = splitmix64(rng)
      let sym = (u0 % num_symbols.to_uint64()).to_int()
      let book = books[sym]
      let is_buy = ((u0 >> 8) & 1UL) == 0UL
      let tier = ((u0 >> 10) % 3UL).to_int()

      // Lot sizes from 100 to 25,000 shares, skewed toward institutional blocks for tier 0
      let base_lots = 1 + ((u1 & 0x3FUL).to_int())
      let mult = if tier == 0 { 400 } else if tier == 1 { 150 } else { 100 }
      let qty = base_lots * mult

      // MEQ fraction: 0%, 25%, 50%, or 80% of order size
      let meq_mode = ((u1 >> 8) & 3UL).to_int()
      let min_qty = match meq_mode {
        0 => 0
        1 => (qty / 4 / 100) * 100
        2 => (qty / 2 / 100) * 100
        _ => ((qty * 4) / 5 / 100) * 100
      }

      let collar_off = (((u1 >> 16) % 25UL).to_int() - 8) * 5
      let limit_ticks = if is_buy {
        book.mid_ticks + collar_off
      } else {
        book.mid_ticks - collar_off
      }

      let ord : DarkOrder = {
        order_id: next_oid,
        symbol_id: sym,
        is_buy,
        qty,
        min_qty,
        limit_ticks,
        tier,
        ts_seq: seq,
        filled: 0,
      }
      next_oid = next_oid + 1
      seq = seq + 1
      if is_buy {
        book.bids.push(ord)
      } else {
        book.asks.push(ord)
      }
    }

    // Drift NBBO midpoint and cross each symbol
    for s = 0; s < num_symbols; s = s + 1 {
      let book = books[s]
      let drift = ((splitmix64(rng) % 9UL).to_int() - 4) * 5
      book.mid_ticks = book.mid_ticks + drift
      let res = run_midpoint_cross(book)
      if !res.valid {
        return 0xDEAD0001UL | wave.to_uint64()
      }
      total_matched = total_matched + res.matched_vol.to_int64()
      h = fnv1a_u64(h, res.matched_vol.to_uint64())
      h = fnv1a_u64(h, res.fill_count.to_uint64())
      h = fnv1a_u64(h, res.pruned_meq.to_uint64())
    }
  }

  // Fold resting book residuals
  for s = 0; s < num_symbols; s = s + 1 {
    let book = books[s]
    h = fnv1a_u64(h, book.bids.length().to_uint64())
    h = fnv1a_u64(h, book.asks.length().to_uint64())
  }
  h = fnv1a_u64(h, total_matched.reinterpret_as_uint64())
  h
}
