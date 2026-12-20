private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Reconciles order books through a call auction with volume, imbalance and midpoint tie-breaking.
private var ask_at = InlineArray<256, Int32>(repeating: 0)
private var bid_at = InlineArray<256, Int32>(repeating: 0)
private var limit_price = InlineArray<1536, Int32>(repeating: 0)
private var quantity = InlineArray<1536, Int32>(repeating: 0)
private var side = InlineArray<1536, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var auction: Int32 = 0
  while (auction < 32) {
    var price: Int32 = 0
    while (price < 256) {
      ask_at[Int(price)] = 0
      bid_at[Int(price)] = 0
      price = price + 1
    }
    var order: Int32 = 0
    var total_buy: Int32 = 0
    while (order < 1536) {
      var direction: Int32 = (order * 37 + (order / 17) * 31 + auction * 41) % 2
      var price: Int32 = 60 + (order * 59 + (order / 37) * auction * 73 + auction * 19) % 137
      var shares: Int32 = 1 + (order * 71 + auction * 31 + (order / 13) * 37) % 105
      limit_price[Int(order)] = price
      quantity[Int(order)] = shares
      side[Int(order)] = direction
      if (direction == 0) {
        ask_at[Int(price)] = ask_at[Int(price)] + shares
      } else {
        bid_at[Int(price)] = bid_at[Int(price)] + shares
        total_buy = total_buy + shares
      }
      order = order + 1
    }
    price = 0
    var open_sell: Int32 = 0
    var open_buy: Int32 = total_buy
    var best_count: Int32 = 0
    var imbalance: Int32 = 1000000
    var proximity: Int32 = 1000000
    var clearing: Int32 = 0
    while (price < 256) {
      open_sell = open_sell + ask_at[Int(price)]
      var count: Int32 = open_sell
      if (open_buy < count) {
        count = open_buy
      }
      var diff: Int32 = open_buy - open_sell
      if (diff < 0) {
        diff = 0 - diff
      }
      var distance: Int32 = price - (119 + auction % 16)
      if (distance < 0) {
        distance = 0 - distance
      }
      if (count > best_count || (count == best_count && diff < imbalance) || (count == best_count && diff == imbalance && distance < proximity)) {
        best_count = count
        imbalance = diff
        proximity = distance
        clearing = price
      }
      open_buy = open_buy - bid_at[Int(price)]
      price = price + 1
    }
    digest = mix(digest, clearing)
    digest = mix(digest, best_count)
    var remaining_buy: Int32 = best_count
    var remaining_sell: Int32 = best_count
    order = 0
    while (order < 1536) {
      var filled: Int32 = 0
      var shares: Int32 = quantity[Int(order)]
      if (side[Int(order)] == 0 && limit_price[Int(order)] <= clearing) {
        filled = remaining_sell
        if (shares < filled) {
          filled = shares
        }
        remaining_sell = remaining_sell - filled
      }
      if (side[Int(order)] == 1 && limit_price[Int(order)] >= clearing) {
        filled = remaining_buy
        if (shares < filled) {
          filled = shares
        }
        remaining_buy = remaining_buy - filled
      }
      if (filled > 0) {
        digest = mix(digest, order)
        digest = mix(digest, filled)
      }
      order = order + 1
    }
    auction = auction + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
