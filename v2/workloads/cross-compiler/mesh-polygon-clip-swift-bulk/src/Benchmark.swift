@_extern(c, "copy_words")
private func bulkCopy(_ output: UnsafeMutableRawPointer, _ input: UnsafeRawPointer, _ count: Int)

private func mix(_ digest: Int, _ value: Int) -> Int {
    (digest * 31 + value) % 16777213
}

// Clips survey mesh triangles to map tiles and accumulates conserved signed polygon area.
private var x_points = InlineArray<12, Int>(repeating: 0)
private var y_points = InlineArray<12, Int>(repeating: 0)
private var next_x = InlineArray<12, Int>(repeating: 0)
private var next_y = InlineArray<12, Int>(repeating: 0)
@_cdecl("benchmark")
public func benchmark() -> Int {
  var digest = 17
  var tile = 0
  while (tile < 28) {
    var triangle = 0
    while (triangle < 576) {
      var i = 0
      while (i < 3) {
        x_points[i] = (triangle * 173 + (triangle / 17) * i * 31 + tile * 13 + i * 137) % 384
        y_points[i] = (triangle * 131 + (triangle / 19) * i * 17 + tile * 43 + i * 163) % 384
        i = i + 1
      }
      var count = 3
      var boundary = 0
      while (boundary < 4 && count > 0) {
        var clips = 0
        var axis = boundary % 2
        var cutoff = 64
        var direction = 1
        if (boundary > 1) {
          cutoff = 320
          direction = -1
        }
        i = 0
        while (i < count) {
          var prior = (i + count - 1) % count
          var a = x_points[prior]
          var b = x_points[i]
          var av = y_points[prior]
          var bv = y_points[i]
          if (axis == 1) {
            a = y_points[prior]
            b = y_points[i]
            av = x_points[prior]
            bv = x_points[i]
          }
          var low = (a - cutoff) * direction
          var high = (b - cutoff) * direction
          if ((low < 0 && high >= 0) || (low >= 0 && high < 0)) {
            var other = av + (bv - av) * (cutoff - a) / (b - a)
            if (axis == 0) {
              next_x[clips] = cutoff
              next_y[clips] = other
            } else {
              next_x[clips] = other
              next_y[clips] = cutoff
            }
            clips = clips + 1
          }
          if (high >= 0) {
            next_x[clips] = x_points[i]
            next_y[clips] = y_points[i]
            clips = clips + 1
          }
          i = i + 1
        }
        i = 0
        // Initialize contiguous working buffers before processing the records.
        if clips > 0 {
          precondition(clips <= 12)
          withUnsafeMutablePointer(to: &x_points) { target in
            withUnsafePointer(to: &next_x) { input in
              bulkCopy(UnsafeMutableRawPointer(target), UnsafeRawPointer(input), clips)
            }
          }
          precondition(clips <= 12)
          withUnsafeMutablePointer(to: &y_points) { target in
            withUnsafePointer(to: &next_y) { input in
              bulkCopy(UnsafeMutableRawPointer(target), UnsafeRawPointer(input), clips)
            }
          }
        }
        i = max(0, clips)
        count = clips
        boundary = boundary + 1
      }
      var signed_area = 0
      i = 0
      while (i < count) {
        var next_point = (i + 1) % count
        signed_area = signed_area + x_points[i] * y_points[next_point] - x_points[next_point] * y_points[i]
        i = i + 1
      }
      if (signed_area < 0) {
        signed_area = 0 - signed_area
      }
      digest = mix(digest, count)
      digest = mix(digest, signed_area)
      triangle = triangle + 1
    }
    tile = tile + 1
  }
  return digest
}
