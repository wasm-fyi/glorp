private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Simplifies dense survey tracks by recursive splitting with an L1-scaled point-to-line error bound.
private var coordinates_y = InlineArray<512, Int32>(repeating: 0)
private var selected = InlineArray<512, Int32>(repeating: 0)
private var stack_left = InlineArray<512, Int32>(repeating: 0)
private var stack_right = InlineArray<512, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var survey: Int32 = 0
  while (survey < 42) {
    var point: Int32 = 0
    while (point < 512) {
      var phase: Int32 = (point * (3 + survey % 5)) % 190
      if (phase >= 95) {
        phase = 190 - phase
      }
      coordinates_y[Int(point)] = phase * (2 + (point / 113) % 3) + (point * 19 + survey * 23) % 27
      selected[Int(point)] = 0
      point = point + 1
    }
    selected[Int(0)] = 1
    selected[Int(511)] = 1
    stack_left[Int(0)] = 0
    stack_right[Int(0)] = 511
    var depth: Int32 = 1
    var tolerance: Int32 = 4 + survey % 14
    while (depth > 0) {
      depth = depth - 1
      var left: Int32 = stack_left[Int(depth)]
      var right: Int32 = stack_right[Int(depth)]
      var dy: Int32 = coordinates_y[Int(right)] - coordinates_y[Int(left)]
      var dx: Int32 = right - left
      var scale: Int32 = dx + dy
      if (dy < 0) {
        scale = dx - dy
      }
      var furthest: Int32 = 0
      var error_value: Int32 = scale * tolerance
      point = left + 1
      while (point < right) {
        var vertical: Int32 = coordinates_y[Int(point)] - coordinates_y[Int(left)]
        var cross: Int32 = vertical * dx - (point - left) * dy
        if (cross < 0) {
          cross = 0 - cross
        }
        if (cross > error_value) {
          error_value = cross
          furthest = point
        }
        point = point + 1
      }
      if (furthest > 0) {
        selected[Int(furthest)] = 1
        stack_left[Int(depth)] = left
        stack_right[Int(depth)] = furthest
        stack_left[Int(depth + 1)] = furthest
        stack_right[Int(depth + 1)] = right
        depth = depth + 2
      }
    }
    point = 0
    while (point < 512) {
      if (selected[Int(point)] == 1) {
        digest = mix(digest, point)
        digest = mix(digest, coordinates_y[Int(point)])
      }
      point = point + 1
    }
    survey = survey + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
