module main

__global (
    optimal []int
    pending_cost []int
    picks []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Finds minimum shipping cost across spare-part package types with stock limits and demand bands.
@[export: 'benchmark']
fn benchmark() int {
    if optimal.len == 0 {
        optimal = []int{len: 769, init: 0}
    }
    if pending_cost.len == 0 {
        pending_cost = []int{len: 769, init: 0}
    }
    if picks.len == 0 {
        picks = []int{len: 3845, init: 0}
    }
  mut digest := 17
  mut center := 0
  for center < 28 {
    mut demand := 0
    for demand <= 768 {
      optimal[demand] = 999999
      demand = demand + 1
    }
    optimal[0] = 0
    mut pack_kind := 0
    for pack_kind < 5 {
      mut units := 11 + (pack_kind * 23 + center * 7) % 43
      mut postage := units * (4 + pack_kind) + (center * 31 + pack_kind * 19) % 53
      mut stock := 6 + (center * 17 + pack_kind * 23) % 12
      demand = 0
      for demand <= 768 {
        mut count := 0
        mut balance := demand
        mut best := 999999
        mut best_count := 0
        for balance >= 0 && count <= stock {
          mut proposed := optimal[balance] + count * postage
          if proposed < best {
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
      for demand <= 768 {
        optimal[demand] = pending_cost[demand]
        demand = demand + 1
      }
      pack_kind = pack_kind + 1
    }
    mut index := 0
    for index < 80 {
      demand = 60 + (index * 17 + center * 13) % 654
      mut candidate := demand
      mut chosen := demand
      mut min_cost := 999999
      for candidate <= demand + 24 {
        mut fee := optimal[candidate] + 13 * (candidate - demand)
        if fee < min_cost {
          min_cost = fee
          chosen = candidate
        }
        candidate = candidate + 1
      }
      digest = mix(digest, min_cost)
      digest = mix(digest, chosen)
      if min_cost < 999999 {
        pack_kind = 5
        for pack_kind > 0 {
          pack_kind = pack_kind - 1
          mut count := picks[pack_kind * 769 + chosen]
          digest = mix(digest, count)
          mut units := 11 + (pack_kind * 23 + center * 7) % 43
          chosen = chosen - count * units
        }
      }
      index = index + 1
    }
    center = center + 1
  }
  return digest
}
