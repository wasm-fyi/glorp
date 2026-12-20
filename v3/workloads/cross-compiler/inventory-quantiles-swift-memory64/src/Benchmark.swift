private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Uses a Fenwick histogram to track stock price percentiles during alternating batched restocks and markdowns.
private var bin_counts = InlineArray<1025, Int32>(repeating: 0)
private var inventory = InlineArray<3072, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var region: Int32 = 0
  while (region < 14) {
    var pos: Int32 = 0
    while (pos < 1025) {
      bin_counts[Int(pos)] = 0
      pos = pos + 1
    }
    var item: Int32 = 0
    while (item < 3072) {
      var price: Int32 = 1 + (item * 23 + (item / 11) * 69 + region * 7) % 1024
      inventory[Int(item)] = price
      pos = price
      while (pos <= 1024) {
        bin_counts[Int(pos)] = bin_counts[Int(pos)] + 1
        var step: Int32 = 1
        while ((pos / step) % 2 == 0) {
          step = step * 2
        }
        pos = pos + step
      }
      item = item + 1
    }
    var order: Int32 = 0
    while (order < 3072) {
      item = (order * 19 + region * 7) % 3072
      var old_price: Int32 = inventory[Int(item)]
      var new_price: Int32 = 1 + (old_price * 5 + (order % 17) * 39 + region) % 1024
      inventory[Int(item)] = new_price
      pos = old_price
      while (pos <= 1024) {
        bin_counts[Int(pos)] = bin_counts[Int(pos)] - 1
        var step: Int32 = 1
        while ((pos / step) % 2 == 0) {
          step = step * 2
        }
        pos = pos + step
      }
      pos = new_price
      while (pos <= 1024) {
        bin_counts[Int(pos)] = bin_counts[Int(pos)] + 1
        var step: Int32 = 1
        while ((pos / step) % 2 == 0) {
          step = step * 2
        }
        pos = pos + step
      }
      if (order % 13 == 0) {
        var target: Int32 = 1 + (order * 179 + region * 7) % 3072
        var jump: Int32 = 1024
        pos = 0
        while (jump > 0) {
          var candidate: Int32 = pos + jump
          if (candidate <= 1024) {
            if (bin_counts[Int(candidate)] < target) {
              target = target - bin_counts[Int(candidate)]
              pos = candidate
            }
          }
          jump = jump / 2
        }
        digest = mix(digest, pos + 1)
      }
      order = order + 1
    }
    region = region + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
