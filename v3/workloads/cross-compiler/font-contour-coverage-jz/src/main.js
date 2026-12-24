function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Rasterizes deterministic polygonal glyph outlines with scanline edge intersections and even-odd supersampling.
const vertices_x = new Int32Array(new ArrayBuffer(4 * 20), 0, 20)
const vertices_y = new Int32Array(new ArrayBuffer(4 * 20), 0, 20)
const crossings = new Int32Array(new ArrayBuffer(4 * 20), 0, 20)
const coverage = new Int32Array(new ArrayBuffer(4 * 64), 0, 64)

function __workloadChecksum() {
  let digest = 17
  let glyph = 0
  while (glyph < 48) {
    let vertex = 0
    while (vertex < 20) {
      let x = 18 + ((vertex * 37 + glyph * 17) % 29)
      let y = 8 + ((vertex * 73 + glyph * 23) % 112)
      if (vertex % 10 >= 5) {
        x = 102 - x
      }
      vertices_x[vertex] = x
      vertices_y[vertex] = y
      vertex = vertex + 1
    }
    let row = 0
    while (row < 64) {
      let col = 0
      while (col < 64) {
        coverage[col] = 0
        col = col + 1
      }
      let subpixel = 0
      while (subpixel < 2) {
        let position = 2 * row + subpixel
        let n = 0
        vertex = 0
        while (vertex < 20) {
          let next_vertex = vertex + 1
          if (vertex % 10 == 9) {
            next_vertex = vertex - 9
          }
          let low = vertex
          let high = next_vertex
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
            let crossing = quot(numerator, dy)
            let slot = n
            let moving = 1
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
        let pair_index = 0
        while (pair_index + 1 < n) {
          let px = crossings[pair_index]
          let stop = crossings[pair_index + 1]
          while (px < stop) {
            col = quot(px, 2)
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


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
