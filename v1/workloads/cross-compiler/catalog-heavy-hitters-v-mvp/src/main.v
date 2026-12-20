module main

__global (
    keys []int
    scores []int
    exact []int
    orders []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Detects heavy-selling catalog items with a bounded Misra-Gries candidate set and an exact reconciliation pass.
@[export: 'benchmark']
fn benchmark() int {
    if keys.len == 0 {
        keys = []int{len: 15, init: 0}
    }
    if scores.len == 0 {
        scores = []int{len: 15, init: 0}
    }
    if exact.len == 0 {
        exact = []int{len: 15, init: 0}
    }
    if orders.len == 0 {
        orders = []int{len: 19200, init: 0}
    }
  mut digest := 17
  mut market := 0
  for market < 24 {
    mut slot := 0
    for slot < 15 {
      keys[slot] = 0
      scores[slot] = 0
      exact[slot] = 0
      slot = slot + 1
    }
    mut order := 0
    for order < 19200 {
      mut sku := (order * 83 + (order / 91) * 31 + market * 37) % 8192
      mut channel := (order * 31 + (order / 41) * 9 + market * 11) % 89
      if channel < 35 {
        sku = (market * 11 + channel % 3 * 79) % 8192
      } else if channel < 51 {
        sku = (market * 13 + channel % 5 * 7) % 8192
      }
      orders[order] = sku
      mut vacancy := 15
      mut match_slot := 15
      slot = 0
      for slot < 15 {
        if scores[slot] == 0 && vacancy == 15 {
          vacancy = slot
        }
        if scores[slot] > 0 && keys[slot] == sku {
          match_slot = slot
        }
        slot = slot + 1
      }
      if match_slot < 15 {
        scores[match_slot] = scores[match_slot] + 1
      } else if vacancy < 15 {
        scores[vacancy] = 1
        keys[vacancy] = sku
      } else {
        slot = 0
        for slot < 15 {
          scores[slot] = scores[slot] - 1
          slot = slot + 1
        }
      }
      order = order + 1
    }
    order = 0
    for order < 19200 {
      slot = 0
      for slot < 15 {
        if scores[slot] > 0 && keys[slot] == orders[order] {
          exact[slot] = exact[slot] + 1
        }
        slot = slot + 1
      }
      order = order + 1
    }
    mut cutoff := 0
    mut emitted := 1
    for emitted > 0 {
      mut winner := 8192
      mut count := 0
      slot = 0
      for slot < 15 {
        if exact[slot] > 1200 && keys[slot] >= cutoff && keys[slot] < winner {
          winner = keys[slot]
          count = exact[slot]
        }
        slot = slot + 1
      }
      if winner < 8192 {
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
