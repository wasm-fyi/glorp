package main

optimal: [769]i32
pending_cost: [769]i32
picks: [3845]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Finds minimum shipping cost across spare-part package types with stock limits and demand bands.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  center: i32 = 0
  for (center < 28) {
    demand: i32 = 0
    for (demand <= 768) {
      optimal[demand] = 999999
      demand = demand + 1
    }
    optimal[0] = 0
    pack_kind: i32 = 0
    for (pack_kind < 5) {
      units: i32 = 11 + (pack_kind * 23 + center * 7) % 43
      postage: i32 = units * (4 + pack_kind) + (center * 31 + pack_kind * 19) % 53
      stock: i32 = 6 + (center * 17 + pack_kind * 23) % 12
      demand = 0
      for (demand <= 768) {
        count: i32 = 0
        balance: i32 = demand
        best: i32 = 999999
        best_count: i32 = 0
        for (balance >= 0 && count <= stock) {
          proposed: i32 = optimal[balance] + count * postage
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
      for (demand <= 768) {
        optimal[demand] = pending_cost[demand]
        demand = demand + 1
      }
      pack_kind = pack_kind + 1
    }
    index: i32 = 0
    for (index < 80) {
      demand = 60 + (index * 17 + center * 13) % 654
      candidate: i32 = demand
      chosen: i32 = demand
      min_cost: i32 = 999999
      for (candidate <= demand + 24) {
        fee: i32 = optimal[candidate] + 13 * (candidate - demand)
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
        for (pack_kind > 0) {
          pack_kind = pack_kind - 1
          count: i32 = picks[pack_kind * 769 + chosen]
          digest = mix(digest, count)
          units: i32 = 11 + (pack_kind * 23 + center * 7) % 43
          chosen = chosen - count * units
        }
      }
      index = index + 1
    }
    center = center + 1
  }
  return digest
}
