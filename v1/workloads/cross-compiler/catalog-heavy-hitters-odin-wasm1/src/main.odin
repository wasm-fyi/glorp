package main

keys: [15]i32
scores: [15]i32
exact: [15]i32
orders: [19200]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Detects heavy-selling catalog items with a bounded Misra-Gries candidate set and an exact reconciliation pass.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  market: i32 = 0
  for (market < 24) {
    slot: i32 = 0
    for (slot < 15) {
      keys[slot] = 0
      scores[slot] = 0
      exact[slot] = 0
      slot = slot + 1
    }
    order: i32 = 0
    for (order < 19200) {
      sku: i32 = (order * 83 + (order / 91) * 31 + market * 37) % 8192
      channel: i32 = (order * 31 + (order / 41) * 9 + market * 11) % 89
      if (channel < 35) {
        sku = (market * 11 + channel % 3 * 79) % 8192
      } else if (channel < 51) {
        sku = (market * 13 + channel % 5 * 7) % 8192
      }
      orders[order] = sku
      vacancy: i32 = 15
      match_slot: i32 = 15
      slot = 0
      for (slot < 15) {
        if (scores[slot] == 0 && vacancy == 15) {
          vacancy = slot
        }
        if (scores[slot] > 0 && keys[slot] == sku) {
          match_slot = slot
        }
        slot = slot + 1
      }
      if (match_slot < 15) {
        scores[match_slot] = scores[match_slot] + 1
      } else if (vacancy < 15) {
        scores[vacancy] = 1
        keys[vacancy] = sku
      } else {
        slot = 0
        for (slot < 15) {
          scores[slot] = scores[slot] - 1
          slot = slot + 1
        }
      }
      order = order + 1
    }
    order = 0
    for (order < 19200) {
      slot = 0
      for (slot < 15) {
        if (scores[slot] > 0 && keys[slot] == orders[order]) {
          exact[slot] = exact[slot] + 1
        }
        slot = slot + 1
      }
      order = order + 1
    }
    cutoff: i32 = 0
    emitted: i32 = 1
    for (emitted > 0) {
      winner: i32 = 8192
      count: i32 = 0
      slot = 0
      for (slot < 15) {
        if (exact[slot] > 1200 && keys[slot] >= cutoff && keys[slot] < winner) {
          winner = keys[slot]
          count = exact[slot]
        }
        slot = slot + 1
      }
      if (winner < 8192) {
        digest = mix(digest, winner)
        digest = mix(digest, count)
        cutoff = winner + 1
      } else {
        emitted = 0
      }
    }
    digest = mix(digest, market)
    market = market + 1
  }
  return digest
}
