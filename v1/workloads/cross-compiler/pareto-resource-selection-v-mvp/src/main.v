module main

__global (
    list_head []int
    list_next []int
    latency []int
    energy []int
    min_energy []int
    accepted []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Extracts nondominated capacity options across cost, latency and energy using an ordered dominance index.
@[export: 'benchmark']
fn benchmark() int {
    if list_head.len == 0 {
        list_head = []int{len: 128, init: 0}
    }
    if list_next.len == 0 {
        list_next = []int{len: 1025, init: 0}
    }
    if latency.len == 0 {
        latency = []int{len: 1025, init: 0}
    }
    if energy.len == 0 {
        energy = []int{len: 1025, init: 0}
    }
    if min_energy.len == 0 {
        min_energy = []int{len: 128, init: 0}
    }
    if accepted.len == 0 {
        accepted = []int{len: 1025, init: 0}
    }
  mut digest := 17
  mut scenario := 0
  for scenario < 38 {
    mut price := 0
    for price < 128 {
      list_head[price] = 0
      min_energy[price] = 256
      price = price + 1
    }
    mut item := 1
    for item <= 1024 {
      price = (item * 47 + (item / 19) * 31 + scenario * 53) % 128
      latency[item] = (item * 13 + (item / 29) * 17 + scenario * 79) % 128
      energy[item] = (item * 37 + (item / 11) * 13 + scenario * 43) % 256
      list_next[item] = list_head[price]
      list_head[price] = item
      accepted[item] = 0
      item = item + 1
    }
    price = 0
    for price < 128 {
      item = list_head[price]
      for item > 0 {
        mut delay := latency[item]
        mut watts := energy[item]
        mut can_take := 1
        mut delay_cut := 0
        for delay_cut <= delay {
          if min_energy[delay_cut] <= watts {
            can_take = 0
          }
          delay_cut = delay_cut + 1
        }
        mut neighbor := list_head[price]
        for neighbor > 0 && can_take > 0 {
          mut friend_delay := latency[neighbor]
          mut friend_watts := energy[neighbor]
          if friend_delay <= delay && friend_watts <= watts {
            if friend_delay < delay || friend_watts < watts {
              can_take = 0
            }
          }
          neighbor = list_next[neighbor]
        }
        accepted[item] = can_take
        item = list_next[item]
      }
      item = list_head[price]
      for item > 0 {
        mut delay := latency[item]
        mut watts := energy[item]
        if watts < min_energy[delay] {
          min_energy[delay] = watts
        }
        item = list_next[item]
      }
      price = price + 1
    }
    item = 1
    for item <= 1024 {
      if accepted[item] == 1 {
        digest = mix(digest, item)
        digest = mix(digest, latency[item] * 256 + energy[item])
      }
      item = item + 1
    }
    digest = mix(digest, scenario)
    scenario = scenario + 1
  }
  return digest
}
