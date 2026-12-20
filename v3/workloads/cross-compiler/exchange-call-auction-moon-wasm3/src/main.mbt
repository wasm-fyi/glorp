// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Reconciles order books through a call auction with volume, imbalance and midpoint tie-breaking.
///|
pub fn benchmark() -> Int {
  let ask_at : FixedArray[Int] = FixedArray::make(256, 0)
  let bid_at : FixedArray[Int] = FixedArray::make(256, 0)
  let limit_price : FixedArray[Int] = FixedArray::make(1536, 0)
  let quantity : FixedArray[Int] = FixedArray::make(1536, 0)
  let side : FixedArray[Int] = FixedArray::make(1536, 0)
  let mut digest = 17
  let mut auction = 0
  while (auction < 32) {
    let mut price = 0
    while (price < 256) {
      ask_at[price] = 0
      bid_at[price] = 0
      price = price + 1
    }
    let mut order = 0
    let mut total_buy = 0
    while (order < 1536) {
      let direction = (order * 37 + (order / 17) * 31 + auction * 41) % 2
      let price = 60 + (order * 59 + (order / 37) * auction * 73 + auction * 19) % 137
      let shares = 1 + (order * 71 + auction * 31 + (order / 13) * 37) % 105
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
    let mut open_sell = 0
    let mut open_buy = total_buy
    let mut best_count = 0
    let mut imbalance = 1000000
    let mut proximity = 1000000
    let mut clearing = 0
    while (price < 256) {
      open_sell = open_sell + ask_at[price]
      let mut count = open_sell
      if (open_buy < count) {
        count = open_buy
      }
      let mut diff = open_buy - open_sell
      if (diff < 0) {
        diff = 0 - diff
      }
      let mut distance = price - (119 + auction % 16)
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
    let mut remaining_buy = best_count
    let mut remaining_sell = best_count
    order = 0
    while (order < 1536) {
      let mut filled = 0
      let shares = quantity[order]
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
