package main

ask_at: [256]i32
bid_at: [256]i32
limit_price: [1536]i32
quantity: [1536]i32
side: [1536]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Reconciles order books through a call auction with volume, imbalance and midpoint tie-breaking.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  auction: i32 = 0
  for (auction < 32) {
    price: i32 = 0
    for (price < 256) {
      ask_at[price] = 0
      bid_at[price] = 0
      price = price + 1
    }
    order: i32 = 0
    total_buy: i32 = 0
    for (order < 1536) {
      direction: i32 = (order * 37 + (order / 17) * 31 + auction * 41) % 2
      price: i32 = 60 + (order * 59 + (order / 37) * auction * 73 + auction * 19) % 137
      shares: i32 = 1 + (order * 71 + auction * 31 + (order / 13) * 37) % 105
      limit_price[order] = price
      quantity[order] = shares
      side[order] = direction
      if (direction == 0) {
        ask_at[price] = ask_at[price] + shares
      } else {
        bid_at[price] = bid_at[price] + shares
        total_buy = total_buy + shares
      }
      order = order + 1
    }
    price = 0
    open_sell: i32 = 0
    open_buy: i32 = total_buy
    best_count: i32 = 0
    imbalance: i32 = 1000000
    proximity: i32 = 1000000
    clearing: i32 = 0
    for (price < 256) {
      open_sell = open_sell + ask_at[price]
      count: i32 = open_sell
      if (open_buy < count) {
        count = open_buy
      }
      diff: i32 = open_buy - open_sell
      if (diff < 0) {
        diff = 0 - diff
      }
      distance: i32 = price - (119 + auction % 16)
      if (distance < 0) {
        distance = 0 - distance
      }
      if (count > best_count || (count == best_count && diff < imbalance) || (count == best_count && diff == imbalance && distance < proximity)) {
        best_count = count
        imbalance = diff
        proximity = distance
        clearing = price
      }
      open_buy = open_buy - bid_at[price]
      price = price + 1
    }
    digest = mix(digest, clearing)
    digest = mix(digest, best_count)
    remaining_buy: i32 = best_count
    remaining_sell: i32 = best_count
    order = 0
    for (order < 1536) {
      filled: i32 = 0
      shares: i32 = quantity[order]
      if (side[order] == 0 && limit_price[order] <= clearing) {
        filled = remaining_sell
        if (shares < filled) {
          filled = shares
        }
        remaining_sell = remaining_sell - filled
      }
      if (side[order] == 1 && limit_price[order] >= clearing) {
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
