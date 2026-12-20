private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Maintains segment-tree minima and maxima for streaming sensor corrections and interval alarm queries.
private var floor_tree = InlineArray<4096, Int32>(repeating: 0)
private var ceil_tree = InlineArray<4096, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var station: Int32 = 0
  while (station < 28) {
    var pos: Int32 = 0
    while (pos < 2048) {
      var value: Int32 = (pos * 113 + (pos / 31) * 73 + station * 19) % 2048
      floor_tree[Int(pos + 2048)] = value
      ceil_tree[Int(pos + 2048)] = value
      pos = pos + 1
    }
    pos = 2047
    while (pos > 0) {
      var lo: Int32 = floor_tree[Int(2 * pos)]
      var hi: Int32 = ceil_tree[Int(2 * pos)]
      if (floor_tree[Int(2 * pos + 1)] < lo) {
        lo = floor_tree[Int(2 * pos + 1)]
      }
      if (ceil_tree[Int(2 * pos + 1)] > hi) {
        hi = ceil_tree[Int(2 * pos + 1)]
      }
      floor_tree[Int(pos)] = lo
      ceil_tree[Int(pos)] = hi
      pos = pos - 1
    }
    var operation: Int32 = 0
    while (operation < 4096) {
      if (operation % 3 == 0) {
        pos = 2048 + (operation * 73 + station * 19) % 2048
        var value: Int32 = (operation * 29 + station * 131 + (operation / 13) * 337) % 2048
        floor_tree[Int(pos)] = value
        ceil_tree[Int(pos)] = value
        pos = pos / 2
        while (pos > 0) {
          var lo: Int32 = floor_tree[Int(2 * pos)]
          var hi: Int32 = ceil_tree[Int(2 * pos)]
          if (floor_tree[Int(2 * pos + 1)] < lo) {
            lo = floor_tree[Int(2 * pos + 1)]
          }
          if (ceil_tree[Int(2 * pos + 1)] > hi) {
            hi = ceil_tree[Int(2 * pos + 1)]
          }
          floor_tree[Int(pos)] = lo
          ceil_tree[Int(pos)] = hi
          pos = pos / 2
        }
      } else {
        var left: Int32 = (operation * 79 + station * 89 + (operation / 17) * 189) % 1976
        var right: Int32 = left + 2 + (operation * 13 + station * 17) % 71
        left = left + 2048
        right = right + 2048
        var low: Int32 = 2048
        var high: Int32 = 0
        while (left < right) {
          if (left % 2 == 1) {
            if (floor_tree[Int(left)] < low) {
              low = floor_tree[Int(left)]
            }
            if (ceil_tree[Int(left)] > high) {
              high = ceil_tree[Int(left)]
            }
            left = left + 1
          }
          if (right % 2 == 1) {
            right = right - 1
            if (floor_tree[Int(right)] < low) {
              low = floor_tree[Int(right)]
            }
            if (ceil_tree[Int(right)] > high) {
              high = ceil_tree[Int(right)]
            }
          }
          left = left / 2
          right = right / 2
        }
        digest = mix(digest, high)
        digest = mix(digest, low)
      }
      operation = operation + 1
    }
    station = station + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
