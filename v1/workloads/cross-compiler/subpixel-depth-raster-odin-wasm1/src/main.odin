package main

depth: [2304]i32
materials: [2304]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Rasterizes projected triangles at pixel centers using integer edges and interpolated depth.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  render_id: i32 = 0
  for (render_id < 16) {
    cell: i32 = 0
    for (cell < 2304) {
      depth[cell] = 65536
      materials[cell] = 0
      cell = cell + 1
    }
    triangle: i32 = 0
    for (triangle < 160) {
      x0: i32 = (triangle * 97 + render_id * 59) % 190
      x1: i32 = x0 + 3 + (triangle * 31 + render_id * 17) % 34
      x2: i32 = x0 + (triangle * 71 + render_id * 19) % 37
      y0: i32 = (triangle * 43 + render_id * 71) % 190
      y1: i32 = y0 + (triangle * 83 + render_id * 13) % 39
      y2: i32 = y0 + 3 + (triangle * 59 + render_id * 29) % 32
      z0: i32 = 32 + (triangle * 71 + render_id * 31) % 919
      z1: i32 = 32 + (triangle * 59 + render_id * 53) % 919
      z2: i32 = 32 + (triangle * 131 + render_id * 13) % 919
      right: i32 = x1
      if (x2 > right) {
        right = x2
      }
      bottom: i32 = y1
      if (y2 > bottom) {
        bottom = y2
      }
      area: i32 = (x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0)
      if (area != 0) {
        direction: i32 = 1
        if (area < 0) {
          area = 0 - area
          direction = -1
        }
        y: i32 = y0 / 4
        for (y < 48 && y * 4 + 2 <= bottom) {
          x: i32 = x0 / 4
          for (x < 48 && x * 4 + 2 <= right) {
            test_x: i32 = x * 4 + 2
            test_y: i32 = y * 4 + 2
            w0: i32 = ((x2 - x1) * (test_y - y1) - (y2 - y1) * (test_x - x1)) * direction
            w1: i32 = ((x0 - x2) * (test_y - y2) - (y0 - y2) * (test_x - x2)) * direction
            w2: i32 = area - w0 - w1
            if (w0 >= 0 && w1 >= 0 && w2 >= 0) {
              cell = y * 48 + x
              estimated: i32 = (w0 * z0 + w1 * z1 + w2 * z2) / area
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
