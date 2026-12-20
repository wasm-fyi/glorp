private func mix(_ digest: Int, _ value: Int) -> Int {
    (digest * 31 + value) % 16777213
}

// Computes exact nearest-hub squared distances with separable one-dimensional lower envelopes.
private var base_map = InlineArray<3072, Int>(repeating: 0)
private var horizontal = InlineArray<3072, Int>(repeating: 0)
private var result_map = InlineArray<3072, Int>(repeating: 0)
private var ridge = InlineArray<64, Int>(repeating: 0)
private var boundary = InlineArray<64, Int>(repeating: 0)
@_cdecl("benchmark")
public func benchmark() -> Int {
  var digest = 17
  var district = 0
  while (district < 22) {
    var x = 0
    while (x < 3072) {
      base_map[x] = 16384
      if ((x * 97 + (x / 29) * 43 + 17 * district) % 199 < 4) {
        base_map[x] = 0
      }
      x = x + 1
    }
    var axis = 0
    while (axis < 2) {
      var lines = 48
      var span = 64
      var value_stride = 1
      if (axis == 1) {
        lines = 64
        span = 48
        value_stride = 64
      }
      var line_id = 0
      while (line_id < lines) {
        var origin = line_id * 64
        if (axis == 1) {
          origin = line_id
        }
        var size = 1
        ridge[0] = 0
        boundary[0] = -16384
        var pos = 1
        while (pos < span) {
          var p = origin + pos * value_stride
          var current = base_map[p]
          if (axis == 1) {
            current = horizontal[p]
          }
          var start_at = 0
          var searching = 1
          while (searching > 0) {
            var prior = ridge[size - 1]
            var q = origin + prior * value_stride
            var previous = base_map[q]
            if (axis == 1) {
              previous = horizontal[q]
            }
            var numerator = current + pos * pos - previous - prior * prior
            var denominator = 2 * (pos - prior)
            start_at = numerator / denominator
            if (numerator > 0 && numerator % denominator > 0) {
              start_at = start_at + 1
            }
            if (start_at > boundary[size - 1]) {
              searching = 0
            } else {
              size = size - 1
            }
          }
          ridge[size] = pos
          boundary[size] = start_at
          size = size + 1
          pos = pos + 1
        }
        var v = 0
        pos = 0
        while (pos < span) {
          var next_id = v + 1
          var choosing = 1
          while (next_id < size && choosing > 0) {
            if (boundary[next_id] <= pos) {
              v = next_id
              next_id = next_id + 1
            } else {
              choosing = 0
            }
          }
          var source_id = ridge[v]
          var delta = pos - source_id
          var q = origin + source_id * value_stride
          var p = origin + pos * value_stride
          if (axis == 0) {
            horizontal[p] = base_map[q] + delta * delta
          } else {
            result_map[p] = horizontal[q] + delta * delta
          }
          pos = pos + 1
        }
        line_id = line_id + 1
      }
      axis = axis + 1
    }
    x = 0
    while (x < 3072) {
      digest = mix(digest, result_map[x])
      x = x + 1
    }
    district = district + 1
  }
  return digest
}
