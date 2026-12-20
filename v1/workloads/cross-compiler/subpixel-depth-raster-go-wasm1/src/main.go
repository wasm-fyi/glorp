package main

var depth [2304]int32
var materials [2304]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Rasterizes projected triangles at pixel centers using integer edges and interpolated depth.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var render_id int32 = 0
  for (render_id < 16) {
    var cell int32 = 0
    for (cell < 2304) {
      depth[cell] = 65536
      materials[cell] = 0
      cell = cell + 1
    }
    var triangle int32 = 0
    for (triangle < 160) {
      var x0 int32 = (triangle * 97 + render_id * 59) % 190
      var x1 int32 = x0 + 3 + (triangle * 31 + render_id * 17) % 34
      var x2 int32 = x0 + (triangle * 71 + render_id * 19) % 37
      var y0 int32 = (triangle * 43 + render_id * 71) % 190
      var y1 int32 = y0 + (triangle * 83 + render_id * 13) % 39
      var y2 int32 = y0 + 3 + (triangle * 59 + render_id * 29) % 32
      var z0 int32 = 32 + (triangle * 71 + render_id * 31) % 919
      var z1 int32 = 32 + (triangle * 59 + render_id * 53) % 919
      var z2 int32 = 32 + (triangle * 131 + render_id * 13) % 919
      var right int32 = x1
      if (x2 > right) {
        right = x2
      }
      var bottom int32 = y1
      if (y2 > bottom) {
        bottom = y2
      }
      var area int32 = (x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0)
      if (area != 0) {
        var direction int32 = 1
        if (area < 0) {
          area = 0 - area
          direction = -1
        }
        var y int32 = y0 / 4
        for (y < 48 && y * 4 + 2 <= bottom) {
          var x int32 = x0 / 4
          for (x < 48 && x * 4 + 2 <= right) {
            var test_x int32 = x * 4 + 2
            var test_y int32 = y * 4 + 2
            var w0 int32 = ((x2 - x1) * (test_y - y1) - (y2 - y1) * (test_x - x1)) * direction
            var w1 int32 = ((x0 - x2) * (test_y - y2) - (y0 - y2) * (test_x - x2)) * direction
            var w2 int32 = area - w0 - w1
            if (w0 >= 0 && w1 >= 0 && w2 >= 0) {
              cell = y * 48 + x
              var estimated int32 = (w0 * z0 + w1 * z1 + w2 * z2) / area
              if (estimated < depth[cell]) {
                depth[cell] = estimated
                materials[cell] = 1 + (triangle * 31 + render_id * 17) % 79
              }
            }
            x = x + 1
          }
          y = y + 1
        }
      }
      triangle = triangle + 1
    }
    cell = 0
    for (cell < 2304) {
      if (materials[cell] > 0) {
        digest = mix(digest, cell)
        digest = mix(digest, materials[cell] * 1024 + depth[cell])
      }
      cell = cell + 1
    }
    render_id = render_id + 1
  }
  return digest
}

func main() {}
