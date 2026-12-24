function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Places map labels at candidate anchors while scoring overlap, viewport clipping and crowding.
const occupancy = new Int32Array(new ArrayBuffer(4 * 3072), 0, 3072)
const weight_map = new Int32Array(new ArrayBuffer(4 * 3072), 0, 3072)
const feature_x = new Int32Array(new ArrayBuffer(4 * 176), 0, 176)
const feature_y = new Int32Array(new ArrayBuffer(4 * 176), 0, 176)

function __workloadChecksum() {
  let digest = 17
  let map_tile = 0
  while (map_tile < 18) {
    let pos = 0
    while (pos < 3072) {
      occupancy[pos] = 0
      let col = pos % 64
      let row = quot(pos, 64)
      weight_map[pos] = (col * 17 + row * 29 + map_tile * 47 + quot(col, 7) * quot(row, 5) * 13) % 11
      pos = pos + 1
    }
    let feature = 0
    while (feature < 176) {
      let x = (feature * 73 + quot(feature, 13) * map_tile * 17 + map_tile * 19) % 64
      let y = (feature * 31 + quot(feature, 11) * map_tile * 17 + map_tile * 73) % 48
      if ((feature + map_tile) % 5 < 3) {
        x = 21 + (feature * 97 + map_tile * 17) % 24
        y = 12 + (feature * 53 + map_tile * 43) % 21
      }
      feature_x[feature] = x
      feature_y[feature] = y
      occupancy[y * 64 + x] = occupancy[y * 64 + x] + 1
      feature = feature + 1
    }
    feature = 0
    while (feature < 176) {
      let width = 4 + (feature * 13 + map_tile * 17) % 18
      let height = 2 + (feature * 43 + map_tile * 31) % 5
      let chosen = 8
      let best_x = 0
      let best_y = 0
      let winning = 1000000
      let anchor = 0
      while (anchor < 8) {
        let left = feature_x[feature]
        let top = feature_y[feature]
        if (anchor % 4 == 0) {
          left = left + 2
        } else if (anchor % 4 == 1) {
          left = left - width - 1
        } else if (anchor % 4 == 2) {
          left = left - quot(width, 2)
        } else {
          left = left - quot(width, 3)
        }
        if (anchor < 4) {
          top = top + 1
        } else {
          top = top - height - 1
        }
        if (left >= 0 && top >= 0 && left + width <= 64 && top + height <= 48) {
          let score = anchor
          let row = 0
          while (row < height) {
            let col = 0
            while (col < width) {
              pos = (top + row) * 64 + left + col
              score = score + weight_map[pos] + occupancy[pos] * 31
              col = col + 1
            }
            row = row + 1
          }
          if (score < winning) {
            winning = score
            chosen = anchor
            best_x = left
            best_y = top
          }
        }
        anchor = anchor + 1
      }
      digest = mix(digest, chosen)
      if (chosen < 8) {
        let row = 0
        while (row < height) {
          let col = 0
          while (col < width) {
            pos = (best_y + row) * 64 + best_x + col
            occupancy[pos] = occupancy[pos] + 1
            col = col + 1
          }
          row = row + 1
        }
        digest = mix(digest, winning)
        digest = mix(digest, best_y * 64 + best_x)
      }
      feature = feature + 1
    }
    map_tile = map_tile + 1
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
