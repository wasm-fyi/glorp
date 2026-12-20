module main

__global (
    ask_at []int
    bid_at []int
    limit_price []int
    quantity []int
    side []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Reconciles order books through a call auction with volume, imbalance and midpoint tie-breaking.
@[export: 'benchmark']
fn benchmark() int {
    if ask_at.len == 0 {
        ask_at = []int{len: 256, init: 0}
    }
    if bid_at.len == 0 {
        bid_at = []int{len: 256, init: 0}
    }
    if limit_price.len == 0 {
        limit_price = []int{len: 1536, init: 0}
    }
    if quantity.len == 0 {
        quantity = []int{len: 1536, init: 0}
    }
    if side.len == 0 {
        side = []int{len: 1536, init: 0}
    }
  mut digest := 17
  mut auction := 0
  for auction < 32 {
    mut price := 0
    for price < 256 {
      ask_at[price] = 0
      bid_at[price] = 0
      price = price + 1
    }
    mut order := 0
    mut total_buy := 0
    for order < 1536 {
      mut direction := (order * 37 + (order / 17) * 31 + auction * 41) % 2
      mut price_2 := 60 + (order * 59 + (order / 37) * auction * 73 + auction * 19) % 137
      mut shares := 1 + (order * 71 + auction * 31 + (order / 13) * 37) % 105
      limit_price[order] = price_2
      quantity[order] = shares
      side[order] = direction
      if direction == 0 {
        ask_at[price_2] = ask_at[price_2] + shares
      } else {
        bid_at[price_2] = bid_at[price_2] + shares
        total_buy = total_buy + shares
      }
      order = order + 1
    }
    price = 0
    mut open_sell := 0
    mut open_buy := total_buy
    mut best_count := 0
    mut imbalance := 1000000
    mut proximity := 1000000
    mut clearing := 0
    for price < 256 {
      open_sell = open_sell + ask_at[price]
      mut count := open_sell
      if open_buy < count {
        count = open_buy
      }
      mut diff := open_buy - open_sell
      if diff < 0 {
        diff = 0 - diff
      }
      mut distance := price - (119 + auction % 16)
      if distance < 0 {
        distance = 0 - distance
      }
      if count > best_count || (count == best_count && diff < imbalance) || (count == best_count && diff == imbalance && distance < proximity) {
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
    mut remaining_buy := best_count
    mut remaining_sell := best_count
    order = 0
    for order < 1536 {
      mut filled := 0
      mut shares := quantity[order]
      if side[order] == 0 && limit_price[order] <= clearing {
        filled = remaining_sell
        if shares < filled {
          filled = shares
        }
        remaining_sell = remaining_sell - filled
      }
      if side[order] == 1 && limit_price[order] >= clearing {
        filled = remaining_buy
        if shares < filled {
          filled = shares
        }
        remaining_buy = remaining_buy - filled
      }
      if filled > 0 {
        digest = mix(digest, order)
        digest = mix(digest, filled)
      }
      order = order + 1
    }
    auction = auction + 1
  }
  return digest
}
