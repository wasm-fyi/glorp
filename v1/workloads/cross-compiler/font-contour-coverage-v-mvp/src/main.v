module main

__global (
    vertices_x []int
    vertices_y []int
    crossings []int
    coverage []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Rasterizes deterministic polygonal glyph outlines with scanline edge intersections and even-odd supersampling.
@[export: 'benchmark']
fn benchmark() int {
    if vertices_x.len == 0 {
        vertices_x = []int{len: 20, init: 0}
    }
    if vertices_y.len == 0 {
        vertices_y = []int{len: 20, init: 0}
    }
    if crossings.len == 0 {
        crossings = []int{len: 20, init: 0}
    }
    if coverage.len == 0 {
        coverage = []int{len: 64, init: 0}
    }
  mut digest := 17
  mut glyph := 0
  for glyph < 48 {
    mut vertex := 0
    for vertex < 20 {
      mut x := 18 + ((vertex * 37 + glyph * 17) % 29)
      mut y := 8 + ((vertex * 73 + glyph * 23) % 112)
      if vertex % 10 >= 5 {
        x = 102 - x
      }
      vertices_x[vertex] = x
      vertices_y[vertex] = y
      vertex = vertex + 1
    }
    mut row := 0
    for row < 64 {
      mut col := 0
      for col < 64 {
        coverage[col] = 0
        col = col + 1
      }
      mut subpixel := 0
      for subpixel < 2 {
        mut position := 2 * row + subpixel
        mut n := 0
        vertex = 0
        for vertex < 20 {
          mut next_vertex := vertex + 1
          if vertex % 10 == 9 {
            next_vertex = vertex - 9
          }
          mut low := vertex
          mut high := next_vertex
          if vertices_y[low] > vertices_y[high] {
            low = next_vertex
            high = vertex
          }
          mut y_low := vertices_y[low]
          mut y_high := vertices_y[high]
          if position >= y_low && position < y_high {
            mut x_low := vertices_x[low]
            mut x_high := vertices_x[high]
            mut dy := y_high - y_low
            mut numerator := x_low * (y_high - position) + x_high * (position - y_low)
            mut crossing := numerator / dy
            mut slot := n
            mut moving := 1
            for slot > 0 && moving > 0 {
              if crossings[slot - 1] > crossing {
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
        mut pair_index := 0
        for pair_index + 1 < n {
          mut px := crossings[pair_index]
          mut stop := crossings[pair_index + 1]
          for px < stop {
            col = px / 2
            coverage[col] = coverage[col] + 1
            px = px + 1
          }
          pair_index = pair_index + 2
        }
        subpixel = subpixel + 1
      }
      col = 0
      for col < 64 {
        digest = mix(digest, coverage[col])
        col = col + 1
      }
      row = row + 1
    }
    glyph = glyph + 1
  }
  return digest
}
