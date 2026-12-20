// Fold benchmark outputs in the same order as the independent model.
function mix(digest: i32, value: i32): i32 {
  return (digest * 31 + value) % 16777213;
}

// Reconciles order books through a call auction with volume, imbalance and midpoint tie-breaking.
const ask_at = new StaticArray<i32>(256);
const bid_at = new StaticArray<i32>(256);
const limit_price = new StaticArray<i32>(1536);
const quantity = new StaticArray<i32>(1536);
const side = new StaticArray<i32>(1536);
export function benchmark(): i32 {
  let digest = 17;
  let auction = 0;
  while (auction < 32) {
    memory.fill(changetype<usize>(ask_at), 0, 256 * 4);
    memory.fill(changetype<usize>(bid_at), 0, 256 * 4);
    let price = 256;
    let order = 0;
    let total_buy = 0;
    while (order < 1536) {
      let direction = (order * 37 + (order / 17) * 31 + auction * 41) % 2;
      let price = 60 + (order * 59 + (order / 37) * auction * 73 + auction * 19) % 137;
      let shares = 1 + (order * 71 + auction * 31 + (order / 13) * 37) % 105;
      limit_price[order] = price;
      quantity[order] = shares;
      side[order] = direction;
      if (direction == 0) {
        ask_at[price] = ask_at[price] + shares;
      } else {
        bid_at[price] = bid_at[price] + shares;
        total_buy = total_buy + shares;
      }
      order = order + 1;
    }
    price = 0;
    let open_sell = 0;
    let open_buy = total_buy;
    let best_count = 0;
    let imbalance = 1000000;
    let proximity = 1000000;
    let clearing = 0;
    while (price < 256) {
      open_sell = open_sell + ask_at[price];
      let count = open_sell;
      if (open_buy < count) {
        count = open_buy;
      }
      let diff = open_buy - open_sell;
      if (diff < 0) {
        diff = 0 - diff;
      }
      let distance = price - (119 + auction % 16);
      if (distance < 0) {
        distance = 0 - distance;
      }
      if (count > best_count || (count == best_count && diff < imbalance) || (count == best_count && diff == imbalance && distance < proximity)) {
        best_count = count;
        imbalance = diff;
        proximity = distance;
        clearing = price;
      }
      open_buy = open_buy - bid_at[price];
      price = price + 1;
    }
    digest = mix(digest, clearing);
    digest = mix(digest, best_count);
    let remaining_buy = best_count;
    let remaining_sell = best_count;
    order = 0;
    while (order < 1536) {
      let filled = 0;
      let shares = quantity[order];
      if (side[order] == 0 && limit_price[order] <= clearing) {
        filled = remaining_sell;
        if (shares < filled) {
          filled = shares;
        }
        remaining_sell = remaining_sell - filled;
      }
      if (side[order] == 1 && limit_price[order] >= clearing) {
        filled = remaining_buy;
        if (shares < filled) {
          filled = shares;
        }
        remaining_buy = remaining_buy - filled;
      }
      if (filled > 0) {
        digest = mix(digest, order);
        digest = mix(digest, filled);
      }
      order = order + 1;
    }
    auction = auction + 1;
  }
  return digest;
}
