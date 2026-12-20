module main

__global (
    supply []int
    return_water []int
    demand []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Solves hot water delivery and return temperatures across a district ring with weather driven withdrawal.
@[export: 'benchmark']
fn benchmark() int {
    if supply.len == 0 {
        supply = []int{len: 192, init: 0}
    }
    if return_water.len == 0 {
        return_water = []int{len: 192, init: 0}
    }
    if demand.len == 0 {
        demand = []int{len: 192, init: 0}
    }
  mut digest := 17
  mut weather := 0
  for weather < 30 {
    mut node := 0
    for node < 192 {
      supply[node] = 0
      return_water[node] = 0
      node = node + 1
    }
    node = 0
    for node < 192 {
      supply[node] = 520 + (13 * node + 31 * weather) % 270
      demand[node] = 8 + (11 * node + 5 * (weather / 3)) % 83
      node = node + 1
    }
    mut sweep := 0
    for sweep < 22 {
      node = 0
      for node < 192 {
        mut inlet := supply[(node + 191) % 192]
        mut outlet := (3 * supply[node] + inlet + 4 * (780 - demand[node])) / 8
        return_water[node] = (3 * outlet + return_water[(node + 1) % 192]) / 4
        supply[node] = outlet
        node = node + 1
      }
      sweep = sweep + 1
    }
    node = 0
    for node < 192 {
      digest = mix(digest, supply[node] - return_water[node] + 900)
      node = node + 1
    }
    weather = weather + 1
  }
  return digest
}
