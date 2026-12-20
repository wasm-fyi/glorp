private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Clips survey mesh triangles to map tiles and accumulates conserved signed polygon area.
private var x_points = InlineArray<12, Int32>(repeating: 0)
private var y_points = InlineArray<12, Int32>(repeating: 0)
private var next_x = InlineArray<12, Int32>(repeating: 0)
private var next_y = InlineArray<12, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var tile: Int32 = 0
  while (tile < 28) {
    var triangle: Int32 = 0
    while (triangle < 576) {
      var i: Int32 = 0
      while (i < 3) {
        x_points[Int(i)] = (triangle * 173 + (triangle / 17) * i * 31 + tile * 13 + i * 137) % 384
        y_points[Int(i)] = (triangle * 131 + (triangle / 19) * i * 17 + tile * 43 + i * 163) % 384
        i = i + 1
      }
      var count: Int32 = 3
      var boundary: Int32 = 0
      while (boundary < 4 && count > 0) {
        var clips: Int32 = 0
        var axis: Int32 = boundary % 2
        var cutoff: Int32 = 64
        var direction: Int32 = 1
        if (boundary > 1) {
          cutoff = 320
          direction = -1
        }
        i = 0
        while (i < count) {
          var prior: Int32 = (i + count - 1) % count
          var a: Int32 = x_points[Int(prior)]
          var b: Int32 = x_points[Int(i)]
          var av: Int32 = y_points[Int(prior)]
          var bv: Int32 = y_points[Int(i)]
          if (axis == 1) {
            a = y_points[Int(prior)]
            b = y_points[Int(i)]
            av = x_points[Int(prior)]
            bv = x_points[Int(i)]
          }
          var low: Int32 = (a - cutoff) * direction
          var high: Int32 = (b - cutoff) * direction
          if ((low < 0 && high >= 0) || (low >= 0 && high < 0)) {
            var other: Int32 = av + (bv - av) * (cutoff - a) / (b - a)
            if (axis == 0) {
              next_x[Int(clips)] = cutoff
              next_y[Int(clips)] = other
            } else {
              next_x[Int(clips)] = other
              next_y[Int(clips)] = cutoff
            }
            clips = clips + 1
          }
          if (high >= 0) {
            next_x[Int(clips)] = x_points[Int(i)]
            next_y[Int(clips)] = y_points[Int(i)]
            clips = clips + 1
          }
          i = i + 1
        }
        i = 0
        while (i < clips) {
          x_points[Int(i)] = next_x[Int(i)]
          y_points[Int(i)] = next_y[Int(i)]
          i = i + 1
        }
        count = clips
        boundary = boundary + 1
      }
      var signed_area: Int32 = 0
      i = 0
      while (i < count) {
        var next_point: Int32 = (i + 1) % count
        signed_area = signed_area + x_points[Int(i)] * y_points[Int(next_point)] - x_points[Int(next_point)] * y_points[Int(i)]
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

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
