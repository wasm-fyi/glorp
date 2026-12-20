private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Builds warehouse picking tours using nearest-neighbor seeding and bounded first-improvement two-opt.
private var coordinates_x = InlineArray<88, Int32>(repeating: 0)
private var coordinates_y = InlineArray<88, Int32>(repeating: 0)
private var distance_map = InlineArray<7744, Int32>(repeating: 0)
private var order_ids = InlineArray<88, Int32>(repeating: 0)
private var picked = InlineArray<88, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var wave: Int32 = 0
  while (wave < 18) {
    var item: Int32 = 0
    while (item < 88) {
      coordinates_x[Int(item)] = (item * 31 + (item / 9) * 71 + wave * 17) % 171
      coordinates_y[Int(item)] = (item * 19 + (item / 11) * 97 + wave * 31) % 147
      picked[Int(item)] = 0
      item = item + 1
    }
    item = 0
    while (item < 88) {
      var other: Int32 = 0
      while (other < 88) {
        var dx: Int32 = coordinates_x[Int(item)] - coordinates_x[Int(other)]
        var dy: Int32 = coordinates_y[Int(item)] - coordinates_y[Int(other)]
        if (dx < 0) {
          dx = 0 - dx
        }
        if (dy < 0) {
          dy = 0 - dy
        }
        distance_map[Int(item * 88 + other)] = dx + dy
        other = other + 1
      }
      item = item + 1
    }
    var current: Int32 = 0
    order_ids[Int(0)] = current
    picked[Int(current)] = 1
    var pos: Int32 = 1
    while (pos < 88) {
      var selected: Int32 = 0
      var best: Int32 = 1000
      item = 0
      while (item < 88) {
        var distance: Int32 = distance_map[Int(current * 88 + item)]
        if (picked[Int(item)] == 0 && distance < best) {
          selected = item
          best = distance
        }
        item = item + 1
      }
      order_ids[Int(pos)] = selected
      picked[Int(selected)] = 1
      current = selected
      pos = pos + 1
    }
    var iteration: Int32 = 0
    var improving: Int32 = 1
    while (iteration < 64 && improving > 0) {
      improving = 0
      var left: Int32 = 0
      while (left < 86 && improving == 0) {
        var a: Int32 = order_ids[Int(left)]
        var b: Int32 = order_ids[Int(left + 1)]
        var right: Int32 = left + 2
        while (right < 88 && improving == 0) {
          var c: Int32 = order_ids[Int(right)]
          var d: Int32 = order_ids[Int((right + 1) % 88)]
          var old_cost: Int32 = distance_map[Int(a * 88 + b)] + distance_map[Int(c * 88 + d)]
          var new_cost: Int32 = distance_map[Int(a * 88 + c)] + distance_map[Int(b * 88 + d)]
          if (new_cost < old_cost) {
            var lo: Int32 = left + 1
            var hi: Int32 = right
            while (lo < hi) {
              var swap: Int32 = order_ids[Int(lo)]
              order_ids[Int(lo)] = order_ids[Int(hi)]
              order_ids[Int(hi)] = swap
              lo = lo + 1
              hi = hi - 1
            }
            improving = 1
          }
          right = right + 1
        }
        left = left + 1
      }
      iteration = iteration + 1
    }
    pos = 0
    var total: Int32 = 0
    while (pos < 88) {
      var a: Int32 = order_ids[Int(pos)]
      var b: Int32 = order_ids[Int((pos + 1) % 88)]
      total = total + distance_map[Int(a * 88 + b)]
      digest = mix(digest, a)
      pos = pos + 1
    }
    digest = mix(digest, total)
    wave = wave + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
