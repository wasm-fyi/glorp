module main

__global (
    energy []int
    price []int
    cheaper []int
    station_stack []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Plans minimum-cost fleet charging with next-cheaper station indexes and a hard battery capacity.
@[export: 'benchmark']
fn benchmark() int {
    if energy.len == 0 {
        energy = []int{len: 192, init: 0}
    }
    if price.len == 0 {
        price = []int{len: 193, init: 0}
    }
    if cheaper.len == 0 {
        cheaper = []int{len: 193, init: 0}
    }
    if station_stack.len == 0 {
        station_stack = []int{len: 193, init: 0}
    }
  mut digest := 17
  mut route := 0
  for route < 32 {
    mut i := 0
    mut capacity := 30 + route % 11
    for i < 192 {
      energy[i] = 2 + (i * 17 + route * 11 + (i / 9) * 23) % 13
      price[i] = 3 + (i * 31 + route * 23 + (i / 11) * 17) % 113
      i = i + 1
    }
    price[192] = 0
    station_stack[0] = 192
    mut used := 1
    i = 192
    for i > 0 {
      i = i - 1
      mut dropping := 1
      for used > 0 && dropping > 0 {
        mut ahead := station_stack[used - 1]
        if price[ahead] >= price[i] {
          used = used - 1
        } else {
          dropping = 0
        }
      }
      cheaper[i] = station_stack[used - 1]
      station_stack[used] = i
      used = used + 1
    }
    mut stored := 0
    mut expense := 0
    i = 0
    for i < 192 {
      mut desired := 0
      mut j := i
      for j < cheaper[i] && desired < capacity {
        desired = desired + energy[j]
        j = j + 1
      }
      if desired > capacity {
        desired = capacity
      }
      if desired > stored {
        expense = expense + (desired - stored) * price[i]
        stored = desired
      }
      stored = stored - energy[i]
      i = i + 1
    }
    digest = mix(digest, expense)
    route = route + 1
  }
  return digest
}
