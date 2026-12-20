package main

var vertices_x [20]int32
var vertices_y [20]int32
var crossings [20]int32
var coverage [64]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Rasterizes deterministic polygonal glyph outlines with scanline edge intersections and even-odd supersampling.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var glyph int32 = 0
  for (glyph < 48) {
    var vertex int32 = 0
    for (vertex < 20) {
      var x int32 = 18 + ((vertex * 37 + glyph * 17) % 29)
      var y int32 = 8 + ((vertex * 73 + glyph * 23) % 112)
      if (vertex % 10 >= 5) {
        x = 102 - x
      }
      vertices_x[vertex] = x
      vertices_y[vertex] = y
      vertex = vertex + 1
    }
    var row int32 = 0
    for (row < 64) {
      var col int32 = 0
      for (col < 64) {
        coverage[col] = 0
        col = col + 1
      }
      var subpixel int32 = 0
      for (subpixel < 2) {
        var position int32 = 2 * row + subpixel
        var n int32 = 0
        vertex = 0
        for (vertex < 20) {
          var next_vertex int32 = vertex + 1
          if (vertex % 10 == 9) {
            next_vertex = vertex - 9
          }
          var low int32 = vertex
          var high int32 = next_vertex
          if (vertices_y[low] > vertices_y[high]) {
            low = next_vertex
            high = vertex
          }
          var y_low int32 = vertices_y[low]
          var y_high int32 = vertices_y[high]
          if (position >= y_low && position < y_high) {
            var x_low int32 = vertices_x[low]
            var x_high int32 = vertices_x[high]
            var dy int32 = y_high - y_low
            var numerator int32 = x_low * (y_high - position) + x_high * (position - y_low)
            var crossing int32 = numerator / dy
            var slot int32 = n
            var moving int32 = 1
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
        var pair_index int32 = 0
        for (pair_index + 1 < n) {
          var px int32 = crossings[pair_index]
          var stop int32 = crossings[pair_index + 1]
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

func main() {}
