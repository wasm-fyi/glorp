private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Rasterizes deterministic polygonal glyph outlines with scanline edge intersections and even-odd supersampling.
private var vertices_x = InlineArray<20, Int32>(repeating: 0)
private var vertices_y = InlineArray<20, Int32>(repeating: 0)
private var crossings = InlineArray<20, Int32>(repeating: 0)
private var coverage = InlineArray<64, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var glyph: Int32 = 0
  while (glyph < 48) {
    var vertex: Int32 = 0
    while (vertex < 20) {
      var x: Int32 = 18 + ((vertex * 37 + glyph * 17) % 29)
      var y: Int32 = 8 + ((vertex * 73 + glyph * 23) % 112)
      if (vertex % 10 >= 5) {
        x = 102 - x
      }
      vertices_x[Int(vertex)] = x
      vertices_y[Int(vertex)] = y
      vertex = vertex + 1
    }
    var row: Int32 = 0
    while (row < 64) {
      var col: Int32 = 0
      while (col < 64) {
        coverage[Int(col)] = 0
        col = col + 1
      }
      var subpixel: Int32 = 0
      while (subpixel < 2) {
        var position: Int32 = 2 * row + subpixel
        var n: Int32 = 0
        vertex = 0
        while (vertex < 20) {
          var next_vertex: Int32 = vertex + 1
          if (vertex % 10 == 9) {
            next_vertex = vertex - 9
          }
          var low: Int32 = vertex
          var high: Int32 = next_vertex
          if (vertices_y[Int(low)] > vertices_y[Int(high)]) {
            low = next_vertex
            high = vertex
          }
          var y_low: Int32 = vertices_y[Int(low)]
          var y_high: Int32 = vertices_y[Int(high)]
          if (position >= y_low && position < y_high) {
            var x_low: Int32 = vertices_x[Int(low)]
            var x_high: Int32 = vertices_x[Int(high)]
            var dy: Int32 = y_high - y_low
            var numerator: Int32 = x_low * (y_high - position) + x_high * (position - y_low)
            var crossing: Int32 = numerator / dy
            var slot: Int32 = n
            var moving: Int32 = 1
            while (slot > 0 && moving > 0) {
              if (crossings[Int(slot - 1)] > crossing) {
                crossings[Int(slot)] = crossings[Int(slot - 1)]
                slot = slot - 1
              } else {
                moving = 0
              }
            }
            crossings[Int(slot)] = crossing
            n = n + 1
          }
          vertex = vertex + 1
        }
        var pair_index: Int32 = 0
        while (pair_index + 1 < n) {
          var px: Int32 = crossings[Int(pair_index)]
          var stop: Int32 = crossings[Int(pair_index + 1)]
          while (px < stop) {
            col = px / 2
            coverage[Int(col)] = coverage[Int(col)] + 1
            px = px + 1
          }
          pair_index = pair_index + 2
        }
        subpixel = subpixel + 1
      }
      col = 0
      while (col < 64) {
        digest = mix(digest, coverage[Int(col)])
        col = col + 1
      }
      row = row + 1
    }
    glyph = glyph + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
