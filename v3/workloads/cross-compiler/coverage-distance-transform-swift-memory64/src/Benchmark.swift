private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Computes exact nearest-hub squared distances with separable one-dimensional lower envelopes.
private var base_map = InlineArray<3072, Int32>(repeating: 0)
private var horizontal = InlineArray<3072, Int32>(repeating: 0)
private var result_map = InlineArray<3072, Int32>(repeating: 0)
private var ridge = InlineArray<64, Int32>(repeating: 0)
private var boundary = InlineArray<64, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var district: Int32 = 0
  while (district < 22) {
    var x: Int32 = 0
    while (x < 3072) {
      base_map[Int(x)] = 16384
      if ((x * 97 + (x / 29) * 43 + 17 * district) % 199 < 4) {
        base_map[Int(x)] = 0
      }
      x = x + 1
    }
    var axis: Int32 = 0
    while (axis < 2) {
      var lines: Int32 = 48
      var span: Int32 = 64
      var value_stride: Int32 = 1
      if (axis == 1) {
        lines = 64
        span = 48
        value_stride = 64
      }
      var line_id: Int32 = 0
      while (line_id < lines) {
        var origin: Int32 = line_id * 64
        if (axis == 1) {
          origin = line_id
        }
        var size: Int32 = 1
        ridge[Int(0)] = 0
        boundary[Int(0)] = -16384
        var pos: Int32 = 1
        while (pos < span) {
          var p: Int32 = origin + pos * value_stride
          var current: Int32 = base_map[Int(p)]
          if (axis == 1) {
            current = horizontal[Int(p)]
          }
          var start_at: Int32 = 0
          var searching: Int32 = 1
          while (searching > 0) {
            var prior: Int32 = ridge[Int(size - 1)]
            var q: Int32 = origin + prior * value_stride
            var previous: Int32 = base_map[Int(q)]
            if (axis == 1) {
              previous = horizontal[Int(q)]
            }
            var numerator: Int32 = current + pos * pos - previous - prior * prior
            var denominator: Int32 = 2 * (pos - prior)
            start_at = numerator / denominator
            if (numerator > 0 && numerator % denominator > 0) {
              start_at = start_at + 1
            }
            if (start_at > boundary[Int(size - 1)]) {
              searching = 0
            } else {
              size = size - 1
            }
          }
          ridge[Int(size)] = pos
          boundary[Int(size)] = start_at
          size = size + 1
          pos = pos + 1
        }
        var v: Int32 = 0
        pos = 0
        while (pos < span) {
          var next_id: Int32 = v + 1
          var choosing: Int32 = 1
          while (next_id < size && choosing > 0) {
            if (boundary[Int(next_id)] <= pos) {
              v = next_id
              next_id = next_id + 1
            } else {
              choosing = 0
            }
          }
          var source_id: Int32 = ridge[Int(v)]
          var delta: Int32 = pos - source_id
          var q: Int32 = origin + source_id * value_stride
          var p: Int32 = origin + pos * value_stride
          if (axis == 0) {
            horizontal[Int(p)] = base_map[Int(q)] + delta * delta
          } else {
            result_map[Int(p)] = horizontal[Int(q)] + delta * delta
          }
          pos = pos + 1
        }
        line_id = line_id + 1
      }
      axis = axis + 1
    }
    x = 0
    while (x < 3072) {
      digest = mix(digest, result_map[Int(x)])
      x = x + 1
    }
    district = district + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
