module main

__global (
    depth []int
    materials []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Rasterizes projected triangles at pixel centers using integer edges and interpolated depth.
@[export: 'benchmark']
fn benchmark() int {
    if depth.len == 0 {
        depth = []int{len: 2304, init: 0}
    }
    if materials.len == 0 {
        materials = []int{len: 2304, init: 0}
    }
  mut digest := 17
  mut render_id := 0
  for render_id < 16 {
    mut cell := 0
    for cell < 2304 {
      depth[cell] = 65536
      materials[cell] = 0
      cell = cell + 1
    }
    mut triangle := 0
    for triangle < 160 {
      mut x0 := (triangle * 97 + render_id * 59) % 190
      mut x1 := x0 + 3 + (triangle * 31 + render_id * 17) % 34
      mut x2 := x0 + (triangle * 71 + render_id * 19) % 37
      mut y0 := (triangle * 43 + render_id * 71) % 190
      mut y1 := y0 + (triangle * 83 + render_id * 13) % 39
      mut y2 := y0 + 3 + (triangle * 59 + render_id * 29) % 32
      mut z0 := 32 + (triangle * 71 + render_id * 31) % 919
      mut z1 := 32 + (triangle * 59 + render_id * 53) % 919
      mut z2 := 32 + (triangle * 131 + render_id * 13) % 919
      mut right := x1
      if x2 > right {
        right = x2
      }
      mut bottom := y1
      if y2 > bottom {
        bottom = y2
      }
      mut area := (x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0)
      if area != 0 {
        mut direction := 1
        if area < 0 {
          area = 0 - area
          direction = -1
        }
        mut y := y0 / 4
        for y < 48 && y * 4 + 2 <= bottom {
          mut x := x0 / 4
          for x < 48 && x * 4 + 2 <= right {
            mut test_x := x * 4 + 2
            mut test_y := y * 4 + 2
            mut w0 := ((x2 - x1) * (test_y - y1) - (y2 - y1) * (test_x - x1)) * direction
            mut w1 := ((x0 - x2) * (test_y - y2) - (y0 - y2) * (test_x - x2)) * direction
            mut w2 := area - w0 - w1
            if w0 >= 0 && w1 >= 0 && w2 >= 0 {
              cell = y * 48 + x
              mut estimated := (w0 * z0 + w1 * z1 + w2 * z2) / area
              if estimated < depth[cell] {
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
    for cell < 2304 {
      if materials[cell] > 0 {
        digest = mix(digest, cell)
        digest = mix(digest, materials[cell] * 1024 + depth[cell])
      }
      cell = cell + 1
    }
    render_id = render_id + 1
  }
  return digest
}
