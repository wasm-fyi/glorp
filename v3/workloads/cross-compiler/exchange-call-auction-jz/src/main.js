function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Reconciles order books through a call auction with volume, imbalance and midpoint tie-breaking.
const ask_at = new Int32Array(new ArrayBuffer(4 * 256), 0, 256)
const bid_at = new Int32Array(new ArrayBuffer(4 * 256), 0, 256)
const limit_price = new Int32Array(new ArrayBuffer(4 * 1536), 0, 1536)
const quantity = new Int32Array(new ArrayBuffer(4 * 1536), 0, 1536)
const side = new Int32Array(new ArrayBuffer(4 * 1536), 0, 1536)

function __workloadChecksum() {
  let digest = 17
  let auction = 0
  while (auction < 32) {
    let price = 0
    while (price < 256) {
      ask_at[price] = 0
      bid_at[price] = 0
      price = price + 1
    }
    let order = 0
    let total_buy = 0
    while (order < 1536) {
      let direction = (order * 37 + quot(order, 17) * 31 + auction * 41) % 2
      let price = 60 + (order * 59 + quot(order, 37) * auction * 73 + auction * 19) % 137
      let shares = 1 + (order * 71 + auction * 31 + quot(order, 13) * 37) % 105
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
    let open_sell = 0
    let open_buy = total_buy
    let best_count = 0
    let imbalance = 1000000
    let proximity = 1000000
    let clearing = 0
    while (price < 256) {
      open_sell = open_sell + ask_at[price]
      let count = open_sell
      if (open_buy < count) {
        count = open_buy
      }
      let diff = open_buy - open_sell
      if (diff < 0) {
        diff = 0 - diff
      }
      let distance = price - (119 + auction % 16)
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
    let remaining_buy = best_count
    let remaining_sell = best_count
    order = 0
    while (order < 1536) {
      let filled = 0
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


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
