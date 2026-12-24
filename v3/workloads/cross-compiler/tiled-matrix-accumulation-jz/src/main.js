function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Multiplies signed sensor calibration matrices in blocked order and folds row totals and extrema.
const left_map = new Int32Array(new ArrayBuffer(4 * 3072), 0, 3072)
const right_map = new Int32Array(new ArrayBuffer(4 * 3072), 0, 3072)
const product_map = new Int32Array(new ArrayBuffer(4 * 2304), 0, 2304)

function __workloadChecksum() {
  let digest = 17
  let run_id = 0
  while (run_id < 18) {
    let pos = 0
    while (pos < 3072) {
      let row = quot(pos, 64)
      let col = pos % 64
      left_map[pos] = (47 * row + 71 * col + quot(row, 7) * quot(col, 11) * 31 + run_id * 19) % 117 - 57
      right_map[pos] = (71 * row + 31 * col + quot(row, 9) * quot(col, 7) * 19 + run_id * 31) % 117 - 57
      pos = pos + 1
    }
    pos = 0
    while (pos < 2304) {
      product_map[pos] = 0
      pos = pos + 1
    }
    let block_row = 0
    while (block_row < 48) {
      let block_col = 0
      while (block_col < 48) {
        let block_inner = 0
        while (block_inner < 64) {
          let row = block_row
          while (row < block_row + 8) {
            let col = block_col
            while (col < block_col + 8) {
              let value = product_map[row * 48 + col]
              let inner = block_inner
              while (inner < block_inner + 8) {
                value = value + left_map[row * 64 + inner] * right_map[col * 64 + inner]
                inner = inner + 1
              }
              product_map[row * 48 + col] = value
              col = col + 1
            }
            row = row + 1
          }
          block_inner = block_inner + 8
        }
        block_col = block_col + 8
      }
      block_row = block_row + 8
    }
    let row = 0
    while (row < 48) {
      let col = 0
      let largest = 0
      let accumulated = 0
      while (col < 48) {
        let value = product_map[row * 48 + col]
        accumulated = accumulated + value
        if (value < 0) {
          value = 0 - value
        }
        if (value > largest) {
          largest = value
        }
        col = col + 1
      }
      digest = mix(digest, largest)
      digest = mix(digest, accumulated + 11000000)
      row = row + 1
    }
    run_id = run_id + 1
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
