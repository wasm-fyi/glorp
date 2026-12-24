function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Rasterizes projected triangles at pixel centers using integer edges and interpolated depth.
const depth = new Int32Array(new ArrayBuffer(4 * 2304), 0, 2304)
const materials = new Int32Array(new ArrayBuffer(4 * 2304), 0, 2304)

function __workloadChecksum() {
  let digest = 17
  let render_id = 0
  while (render_id < 16) {
    let cell = 0
    while (cell < 2304) {
      depth[cell] = 65536
      materials[cell] = 0
      cell = cell + 1
    }
    let triangle = 0
    while (triangle < 160) {
      let x0 = (triangle * 97 + render_id * 59) % 190
      let x1 = x0 + 3 + (triangle * 31 + render_id * 17) % 34
      let x2 = x0 + (triangle * 71 + render_id * 19) % 37
      let y0 = (triangle * 43 + render_id * 71) % 190
      let y1 = y0 + (triangle * 83 + render_id * 13) % 39
      let y2 = y0 + 3 + (triangle * 59 + render_id * 29) % 32
      let z0 = 32 + (triangle * 71 + render_id * 31) % 919
      let z1 = 32 + (triangle * 59 + render_id * 53) % 919
      let z2 = 32 + (triangle * 131 + render_id * 13) % 919
      let right = x1
      if (x2 > right) {
        right = x2
      }
      let bottom = y1
      if (y2 > bottom) {
        bottom = y2
      }
      let area = (x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0)
      if (area != 0) {
        let direction = 1
        if (area < 0) {
          area = 0 - area
          direction = -1
        }
        let y = quot(y0, 4)
        while (y < 48 && y * 4 + 2 <= bottom) {
          let x = quot(x0, 4)
          while (x < 48 && x * 4 + 2 <= right) {
            let test_x = x * 4 + 2
            let test_y = y * 4 + 2
            let w0 = ((x2 - x1) * (test_y - y1) - (y2 - y1) * (test_x - x1)) * direction
            let w1 = ((x0 - x2) * (test_y - y2) - (y0 - y2) * (test_x - x2)) * direction
            let w2 = area - w0 - w1
            if (w0 >= 0 && w1 >= 0 && w2 >= 0) {
              cell = y * 48 + x
              let estimated = quot(w0 * z0 + w1 * z1 + w2 * z2, area)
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
    while (cell < 2304) {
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


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
