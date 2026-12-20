private func mix(_ digest: Int, _ value: Int) -> Int {
    (digest * 31 + value) % 16777213
}

// Extracts nondominated capacity options across cost, latency and energy using an ordered dominance index.
private var list_head = InlineArray<128, Int>(repeating: 0)
private var list_next = InlineArray<1025, Int>(repeating: 0)
private var latency = InlineArray<1025, Int>(repeating: 0)
private var energy = InlineArray<1025, Int>(repeating: 0)
private var min_energy = InlineArray<128, Int>(repeating: 0)
private var accepted = InlineArray<1025, Int>(repeating: 0)
private func computeResult() -> Int {
  var digest = 17
  var scenario = 0
  while (scenario < 38) {
    var price = 0
    while (price < 128) {
      list_head[price] = 0
      min_energy[price] = 256
      price = price + 1
    }
    var item = 1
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
        var delay = latency[item]
        var watts = energy[item]
        var can_take = 1
        var delay_cut = 0
        while (delay_cut <= delay) {
          if (min_energy[delay_cut] <= watts) {
            can_take = 0
          }
          delay_cut = delay_cut + 1
        }
        var neighbor = list_head[price]
        while (neighbor > 0 && can_take > 0) {
          var friend_delay = latency[neighbor]
          var friend_watts = energy[neighbor]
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
        var delay = latency[item]
        var watts = energy[item]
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

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
