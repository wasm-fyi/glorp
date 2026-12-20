// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Rasterizes deterministic polygonal glyph outlines with scanline edge intersections and even-odd supersampling.
///|
pub fn benchmark() -> Int {
  let vertices_x : FixedArray[Int] = FixedArray::make(20, 0)
  let vertices_y : FixedArray[Int] = FixedArray::make(20, 0)
  let crossings : FixedArray[Int] = FixedArray::make(20, 0)
  let coverage : FixedArray[Int] = FixedArray::make(64, 0)
  let mut digest = 17
  let mut glyph = 0
  while (glyph < 48) {
    let mut vertex = 0
    while (vertex < 20) {
      let mut x = 18 + ((vertex * 37 + glyph * 17) % 29)
      let y = 8 + ((vertex * 73 + glyph * 23) % 112)
      if (vertex % 10 >= 5) {
        x = 102 - x
      }
      vertices_x[vertex] = x
      vertices_y[vertex] = y
      vertex = vertex + 1
    }
    let mut row = 0
    while (row < 64) {
      let mut col = 0
      while (col < 64) {
        coverage[col] = 0
        col = col + 1
      }
      let mut subpixel = 0
      while (subpixel < 2) {
        let position = 2 * row + subpixel
        let mut n = 0
        vertex = 0
        while (vertex < 20) {
          let mut next_vertex = vertex + 1
          if (vertex % 10 == 9) {
            next_vertex = vertex - 9
          }
          let mut low = vertex
          let mut high = next_vertex
          if (vertices_y[low] > vertices_y[high]) {
            low = next_vertex
            high = vertex
          }
          let y_low = vertices_y[low]
          let y_high = vertices_y[high]
          if (position >= y_low && position < y_high) {
            let x_low = vertices_x[low]
            let x_high = vertices_x[high]
            let dy = y_high - y_low
            let numerator = x_low * (y_high - position) + x_high * (position - y_low)
            let crossing = numerator / dy
            let mut slot = n
            let mut moving = 1
            while (slot > 0 && moving > 0) {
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
        let mut pair_index = 0
        while (pair_index + 1 < n) {
          let mut px = crossings[pair_index]
          let stop = crossings[pair_index + 1]
          while (px < stop) {
            col = px / 2
            coverage[col] = coverage[col] + 1
            px = px + 1
          }
          pair_index = pair_index + 2
        }
        subpixel = subpixel + 1
      }
      col = 0
      while (col < 64) {
        digest = mix(digest, coverage[col])
        col = col + 1
      }
      row = row + 1
    }
    glyph = glyph + 1
  }
  return digest
}
