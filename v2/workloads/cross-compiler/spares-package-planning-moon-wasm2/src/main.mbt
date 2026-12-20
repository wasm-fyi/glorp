// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Finds minimum shipping cost across spare-part package types with stock limits and demand bands.
///|
pub fn benchmark() -> Int {
  let optimal : FixedArray[Int] = FixedArray::make(769, 0)
  let pending_cost : FixedArray[Int] = FixedArray::make(769, 0)
  let picks : FixedArray[Int] = FixedArray::make(3845, 0)
  let mut digest = 17
  let mut center = 0
  while (center < 28) {
    let mut demand = 0
    while (demand <= 768) {
      optimal[demand] = 999999
      demand = demand + 1
    }
    optimal[0] = 0
    let mut pack_kind = 0
    while (pack_kind < 5) {
      let units = 11 + (pack_kind * 23 + center * 7) % 43
      let postage = units * (4 + pack_kind) + (center * 31 + pack_kind * 19) % 53
      let stock = 6 + (center * 17 + pack_kind * 23) % 12
      demand = 0
      while (demand <= 768) {
        let mut count = 0
        let mut balance = demand
        let mut best = 999999
        let mut best_count = 0
        while (balance >= 0 && count <= stock) {
          let proposed = optimal[balance] + count * postage
          if (proposed < best) {
            best = proposed
            best_count = count
          }
          balance = balance - units
          count = count + 1
        }
        pending_cost[demand] = best
        picks[pack_kind * 769 + demand] = best_count
        demand = demand + 1
      }
      demand = 0
      while (demand <= 768) {
        optimal[demand] = pending_cost[demand]
        demand = demand + 1
      }
      pack_kind = pack_kind + 1
    }
    let mut index = 0
    while (index < 80) {
      demand = 60 + (index * 17 + center * 13) % 654
      let mut candidate = demand
      let mut chosen = demand
      let mut min_cost = 999999
      while (candidate <= demand + 24) {
        let fee = optimal[candidate] + 13 * (candidate - demand)
        if (fee < min_cost) {
          min_cost = fee
          chosen = candidate
        }
        candidate = candidate + 1
      }
      digest = mix(digest, min_cost)
      digest = mix(digest, chosen)
      if (min_cost < 999999) {
        pack_kind = 5
        while (pack_kind > 0) {
          pack_kind = pack_kind - 1
          let count = picks[pack_kind * 769 + chosen]
          digest = mix(digest, count)
          let units = 11 + (pack_kind * 23 + center * 7) % 43
          chosen = chosen - count * units
        }
      }
      index = index + 1
    }
    center = center + 1
  }
  return digest
}
