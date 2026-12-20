@_extern(c, "clear_words")
private func bulkClear(_ output: UnsafeMutableRawPointer, _ count: Int)

private func mix(_ digest: Int, _ value: Int) -> Int {
    (digest * 31 + value) % 16777213
}

// Simplifies dense survey tracks by recursive splitting with an L1-scaled point-to-line error bound.
private var coordinates_y = InlineArray<512, Int>(repeating: 0)
private var selected = InlineArray<512, Int>(repeating: 0)
private var stack_left = InlineArray<512, Int>(repeating: 0)
private var stack_right = InlineArray<512, Int>(repeating: 0)
@_cdecl("benchmark")
public func benchmark() -> Int {
  var digest = 17
  var survey = 0
  while (survey < 42) {
    var point = 0
    // Initialize contiguous working buffers before processing the records.
    if 512 > 0 {
      precondition(512 <= 512)
      withUnsafeMutablePointer(to: &selected) { target in
        bulkClear(UnsafeMutableRawPointer(target), 512)
      }
    }
    while (point < 512) {
      var phase = (point * (3 + survey % 5)) % 190
      if (phase >= 95) {
        phase = 190 - phase
      }
      coordinates_y[point] = phase * (2 + (point / 113) % 3) + (point * 19 + survey * 23) % 27
      point = point + 1
    }
    selected[0] = 1
    selected[511] = 1
    stack_left[0] = 0
    stack_right[0] = 511
    var depth = 1
    var tolerance = 4 + survey % 14
    while (depth > 0) {
      depth = depth - 1
      var left = stack_left[depth]
      var right = stack_right[depth]
      var dy = coordinates_y[right] - coordinates_y[left]
      var dx = right - left
      var scale = dx + dy
      if (dy < 0) {
        scale = dx - dy
      }
      var furthest = 0
      var error_value = scale * tolerance
      point = left + 1
      while (point < right) {
        var vertical = coordinates_y[point] - coordinates_y[left]
        var cross = vertical * dx - (point - left) * dy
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
        selected[furthest] = 1
        stack_left[depth] = left
        stack_right[depth] = furthest
        stack_left[depth + 1] = furthest
        stack_right[depth + 1] = right
        depth = depth + 2
      }
    }
    point = 0
    while (point < 512) {
      if (selected[point] == 1) {
        digest = mix(digest, point)
        digest = mix(digest, coordinates_y[point])
      }
      point = point + 1
    }
    survey = survey + 1
  }
  return digest
}
