// Size-priority comparator: tier ASC, qty DESC, ts_seq ASC
fn order_higher_priority(a : DarkOrder, b : DarkOrder) -> Bool {
  if a.tier != b.tier {
    return a.tier < b.tier
  }
  if a.qty != b.qty {
    return a.qty > b.qty
  }
  a.ts_seq < b.ts_seq
}

fn sort_size_priority(orders : Array[DarkOrder]) -> Unit {
  let n = orders.length()
  for i = 1; i < n; i = i + 1 {
    let key = orders[i]
    let mut j = i - 1
    while j >= 0 && order_higher_priority(key, orders[j]) {
      orders[j + 1] = orders[j]
      j = j - 1
    }
    orders[j + 1] = key
  }
}

fn compute_pro_rata_alloc(
  orders : Array[DarkOrder],
  active : Array[Bool],
  cross_vol : Int,
  side_total : Int
) -> Array[Int] {
  let n = orders.length()
  let allocs : Array[Int] = Array::make(n, 0)
  if cross_vol <= 0 || side_total <= 0 {
    return allocs
  }
  if side_total == cross_vol {
    for i = 0; i < n; i = i + 1 {
      if active[i] {
        allocs[i] = orders[i].qty
      }
    }
    return allocs
  }

  let mut allocated = 0
  let v64 = cross_vol.to_int64()
  let tot64 = side_total.to_int64()
  for i = 0; i < n; i = i + 1 {
    if active[i] {
      let q64 = orders[i].qty.to_int64()
      let base = ((v64 * q64) / tot64).to_int()
      allocs[i] = base
      allocated = allocated + base
    }
  }

  // Distribute residual shares 1 lot (or remaining shares) in size-priority order
  let mut rem = cross_vol - allocated
  let mut i = 0
  while rem > 0 && i < n {
    if active[i] {
      let room = orders[i].qty - allocs[i]
      if room > 0 {
        let give = if rem < room { rem } else { room }
        allocs[i] = allocs[i] + give
        rem = rem - give
      }
    }
    i = i + 1
  }
  allocs
}

pub fn run_midpoint_cross(book : SymbolBook) -> CrossResult {
  let mid = book.mid_ticks

  // Gather collar-eligible orders with qty > 0 and qty >= min_qty
  let elig_bids : Array[DarkOrder] = []
  for i = 0; i < book.bids.length(); i = i + 1 {
    let o = book.bids[i]
    if o.qty > 0 && o.qty >= o.min_qty && o.limit_ticks >= mid {
      elig_bids.push(o)
    }
  }

  let elig_asks : Array[DarkOrder] = []
  for i = 0; i < book.asks.length(); i = i + 1 {
    let o = book.asks[i]
    if o.qty > 0 && o.qty >= o.min_qty && o.limit_ticks <= mid {
      elig_asks.push(o)
    }
  }

  if elig_bids.length() == 0 || elig_asks.length() == 0 {
    return { matched_vol: 0, fill_count: 0, pruned_meq: 0, valid: true }
  }

  sort_size_priority(elig_bids)
  sort_size_priority(elig_asks)

  let nb = elig_bids.length()
  let na = elig_asks.length()
  let bid_active : Array[Bool] = Array::make(nb, true)
  let ask_active : Array[Bool] = Array::make(na, true)
  let mut pruned = 0

  let mut final_bids : Array[Int] = []
  let mut final_asks : Array[Int] = []
  let mut final_vol = 0

  // Iterative MEQ fixed-point solver
  let mut done = false
  while !done {
    let mut sum_b = 0
    for i = 0; i < nb; i = i + 1 {
      if bid_active[i] {
        sum_b = sum_b + elig_bids[i].qty
      }
    }
    let mut sum_a = 0
    for i = 0; i < na; i = i + 1 {
      if ask_active[i] {
        sum_a = sum_a + elig_asks[i].qty
      }
    }
    if sum_b == 0 || sum_a == 0 {
      final_vol = 0
      final_bids = Array::make(nb, 0)
      final_asks = Array::make(na, 0)
      break
    }

    let cross_vol = if sum_b < sum_a { sum_b } else { sum_a }
    let b_allocs = compute_pro_rata_alloc(elig_bids, bid_active, cross_vol, sum_b)
    let a_allocs = compute_pro_rata_alloc(elig_asks, ask_active, cross_vol, sum_a)

    // Find lowest-priority MEQ violator (highest index) across surplus side
    let mut worst_is_bid = false
    let mut worst_idx = -1

    for i = nb - 1; i >= 0; i = i - 1 {
      if bid_active[i] && b_allocs[i] < elig_bids[i].min_qty {
        worst_is_bid = true
        worst_idx = i
        break
      }
    }
    if worst_idx < 0 {
      for i = na - 1; i >= 0; i = i - 1 {
        if ask_active[i] && a_allocs[i] < elig_asks[i].min_qty {
          worst_is_bid = false
          worst_idx = i
          break
        }
      }
    }

    if worst_idx >= 0 {
      if worst_is_bid {
        bid_active[worst_idx] = false
      } else {
        ask_active[worst_idx] = false
      }
      pruned = pruned + 1
    } else {
      final_bids = b_allocs
      final_asks = a_allocs
      final_vol = cross_vol
      done = true
    }
  }

  if final_vol <= 0 {
    return { matched_vol: 0, fill_count: 0, pruned_meq: pruned, valid: true }
  }

  // Commit fills and validate invariants (conservation + MEQ satisfaction)
  let mut sum_bf = 0
  let mut sum_af = 0
  let mut fcount = 0

  for i = 0; i < nb; i = i + 1 {
    let f = final_bids[i]
    if f > 0 {
      if f < elig_bids[i].min_qty || f > elig_bids[i].qty {
        return { matched_vol: 0, fill_count: 0, pruned_meq: pruned, valid: false }
      }
      elig_bids[i].qty = elig_bids[i].qty - f
      elig_bids[i].filled = elig_bids[i].filled + f
      sum_bf = sum_bf + f
      fcount = fcount + 1
    }
  }

  for i = 0; i < na; i = i + 1 {
    let f = final_asks[i]
    if f > 0 {
      if f < elig_asks[i].min_qty || f > elig_asks[i].qty {
        return { matched_vol: 0, fill_count: 0, pruned_meq: pruned, valid: false }
      }
      elig_asks[i].qty = elig_asks[i].qty - f
      elig_asks[i].filled = elig_asks[i].filled + f
      sum_af = sum_af + f
      fcount = fcount + 1
    }
  }

  // Prune exhausted orders from book
  let rem_bids : Array[DarkOrder] = []
  for i = 0; i < book.bids.length(); i = i + 1 {
    if book.bids[i].qty > 0 {
      rem_bids.push(book.bids[i])
    }
  }
  book.bids.clear()
  for i = 0; i < rem_bids.length(); i = i + 1 {
    book.bids.push(rem_bids[i])
  }

  let rem_asks : Array[DarkOrder] = []
  for i = 0; i < book.asks.length(); i = i + 1 {
    if book.asks[i].qty > 0 {
      rem_asks.push(book.asks[i])
    }
  }
  book.asks.clear()
  for i = 0; i < rem_asks.length(); i = i + 1 {
    book.asks.push(rem_asks[i])
  }

  let ok = sum_bf == final_vol && sum_af == final_vol
  { matched_vol: final_vol, fill_count: fcount, pruned_meq: pruned, valid: ok }
}
