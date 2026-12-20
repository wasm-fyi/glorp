package main

var ask_at [256]int32
var bid_at [256]int32
var limit_price [1536]int32
var quantity [1536]int32
var side [1536]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Reconciles order books through a call auction with volume, imbalance and midpoint tie-breaking.
//go:wasmexport benchmark
func benchmark() int32 {
  var digest int32 = 17
  var auction int32 = 0
  for (auction < 32) {
    var price int32 = 0
    for (price < 256) {
      ask_at[price] = 0
      bid_at[price] = 0
      price = price + 1
    }
    var order int32 = 0
    var total_buy int32 = 0
    for (order < 1536) {
      var direction int32 = (order * 37 + (order / 17) * 31 + auction * 41) % 2
      var price int32 = 60 + (order * 59 + (order / 37) * auction * 73 + auction * 19) % 137
      var shares int32 = 1 + (order * 71 + auction * 31 + (order / 13) * 37) % 105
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
    var open_sell int32 = 0
    var open_buy int32 = total_buy
    var best_count int32 = 0
    var imbalance int32 = 1000000
    var proximity int32 = 1000000
    var clearing int32 = 0
    for (price < 256) {
      open_sell = open_sell + ask_at[price]
      var count int32 = open_sell
      if (open_buy < count) {
        count = open_buy
      }
      var diff int32 = open_buy - open_sell
      if (diff < 0) {
        diff = 0 - diff
      }
      var distance int32 = price - (119 + auction % 16)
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
    var remaining_buy int32 = best_count
    var remaining_sell int32 = best_count
    order = 0
    for (order < 1536) {
      var filled int32 = 0
      var shares int32 = quantity[order]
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

func main() {}
