// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Extracts nondominated capacity options across cost, latency and energy using an ordered dominance index.
///|
pub fn benchmark() -> Int {
  let list_head : FixedArray[Int] = FixedArray::make(128, 0)
  let list_next : FixedArray[Int] = FixedArray::make(1025, 0)
  let latency : FixedArray[Int] = FixedArray::make(1025, 0)
  let energy : FixedArray[Int] = FixedArray::make(1025, 0)
  let min_energy : FixedArray[Int] = FixedArray::make(128, 0)
  let accepted : FixedArray[Int] = FixedArray::make(1025, 0)
  let mut digest = 17
  let mut scenario = 0
  while (scenario < 38) {
    let mut price = 0
    while (price < 128) {
      list_head[price] = 0
      min_energy[price] = 256
      price = price + 1
    }
    let mut item = 1
    while (item <= 1024) {
      price = (item * 47 + (item / 19) * 31 + scenario * 53) % 128
      latency[item] = (item * 13 + (item / 29) * 17 + scenario * 79) % 128
      energy[item] = (item * 37 + (item / 11) * 13 + scenario * 43) % 256
      list_next[item] = list_head[price]
      list_head[price] = item
      accepted[item] = 0
      item = item + 1
    }
    price = 0
    while (price < 128) {
      item = list_head[price]
      while (item > 0) {
        let delay = latency[item]
        let watts = energy[item]
        let mut can_take = 1
        let mut delay_cut = 0
        while (delay_cut <= delay) {
          if (min_energy[delay_cut] <= watts) {
            can_take = 0
          }
          delay_cut = delay_cut + 1
        }
        let mut neighbor = list_head[price]
        while (neighbor > 0 && can_take > 0) {
          let friend_delay = latency[neighbor]
          let friend_watts = energy[neighbor]
          if (friend_delay <= delay && friend_watts <= watts) {
            if (friend_delay < delay || friend_watts < watts) {
              can_take = 0
            }
          }
          neighbor = list_next[neighbor]
        }
        accepted[item] = can_take
        item = list_next[item]
      }
      item = list_head[price]
      while (item > 0) {
        let delay = latency[item]
        let watts = energy[item]
        if (watts < min_energy[delay]) {
          min_energy[delay] = watts
        }
        item = list_next[item]
      }
      price = price + 1
    }
    item = 1
    while (item <= 1024) {
      if (accepted[item] == 1) {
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
