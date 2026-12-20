package main

vertices_x: [20]i32
vertices_y: [20]i32
crossings: [20]i32
coverage: [64]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Rasterizes deterministic polygonal glyph outlines with scanline edge intersections and even-odd supersampling.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  glyph: i32 = 0
  for (glyph < 48) {
    vertex: i32 = 0
    for (vertex < 20) {
      x: i32 = 18 + ((vertex * 37 + glyph * 17) % 29)
      y: i32 = 8 + ((vertex * 73 + glyph * 23) % 112)
      if (vertex % 10 >= 5) {
        x = 102 - x
      }
      vertices_x[vertex] = x
      vertices_y[vertex] = y
      vertex = vertex + 1
    }
    row: i32 = 0
    for (row < 64) {
      col: i32 = 0
      for (col < 64) {
        coverage[col] = 0
        col = col + 1
      }
      subpixel: i32 = 0
      for (subpixel < 2) {
        position: i32 = 2 * row + subpixel
        n: i32 = 0
        vertex = 0
        for (vertex < 20) {
          next_vertex: i32 = vertex + 1
          if (vertex % 10 == 9) {
            next_vertex = vertex - 9
          }
          low: i32 = vertex
          high: i32 = next_vertex
          if (vertices_y[low] > vertices_y[high]) {
            low = next_vertex
            high = vertex
          }
          y_low: i32 = vertices_y[low]
          y_high: i32 = vertices_y[high]
          if (position >= y_low && position < y_high) {
            x_low: i32 = vertices_x[low]
            x_high: i32 = vertices_x[high]
            dy: i32 = y_high - y_low
            numerator: i32 = x_low * (y_high - position) + x_high * (position - y_low)
            crossing: i32 = numerator / dy
            slot: i32 = n
            moving: i32 = 1
            for (slot > 0 && moving > 0) {
              if (crossings[slot - 1] > crossing) {
                crossings[slot] = crossings[slot - 1]
                slot = slot - 1
              } else {
                moving = 0
              }
            }
            crossings[slot] = crossing
            n = n + 1
          }
          vertex = vertex + 1
        }
        pair_index: i32 = 0
        for (pair_index + 1 < n) {
          px: i32 = crossings[pair_index]
          stop: i32 = crossings[pair_index + 1]
          for (px < stop) {
            col = px / 2
            coverage[col] = coverage[col] + 1
            px = px + 1
          }
          pair_index = pair_index + 2
        }
        subpixel = subpixel + 1
      }
      col = 0
      for (col < 64) {
        digest = mix(digest, coverage[col])
        col = col + 1
      }
      row = row + 1
    }
    glyph = glyph + 1
  }
  return digest
}
