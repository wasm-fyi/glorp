function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Applies sparse normal equations with row weights and regularization to successive reconstruction frames.
const column_index = new Int32Array(new ArrayBuffer(4 * 5120), 0, 5120)
const matrix_entry = new Int32Array(new ArrayBuffer(4 * 5120), 0, 5120)
const row_starts = new Int32Array(new ArrayBuffer(4 * 641), 0, 641)
const projection = new Int32Array(new ArrayBuffer(4 * 640), 0, 640)
const estimate = new Int32Array(new ArrayBuffer(4 * 512), 0, 512)
const gradient = new Int32Array(new ArrayBuffer(4 * 512), 0, 512)

function __workloadChecksum() {
  let digest = 17
  let frame = 0
  while (frame < 18) {
    let row = 0
    let used = 0
    while (row < 640) {
      row_starts[row] = used
      let count = 2 + (row * 19 + frame * 11) % 7
      let entry = 0
      while (entry < count) {
        column_index[used] = (row * 17 + entry * entry * 23 + frame * 7) % 512
        matrix_entry[used] = 1 + (row * 13 + entry * 29 + frame) % 11
        used = used + 1
        entry = entry + 1
      }
      projection[row] = 0
      row = row + 1
    }
    row_starts[640] = used
    let column = 0
    while (column < 512) {
      estimate[column] = (column * 97 + frame * 19) % 251
      gradient[column] = 0
      column = column + 1
    }
    let iteration = 0
    while (iteration < 24) {
      row = 0
      while (row < 640) {
        let entry = row_starts[row]
        let end_row = row_starts[row + 1]
        let s = 0
        while (entry < end_row) {
          column = column_index[entry]
          s = s + matrix_entry[entry] * estimate[column]
          entry = entry + 1
        }
        projection[row] = s * (1 + row % 5)
        row = row + 1
      }
      row = 0
      while (row < 640) {
        let entry = row_starts[row]
        let end_row = row_starts[row + 1]
        while (entry < end_row) {
          column = column_index[entry]
          gradient[column] = gradient[column] + matrix_entry[entry] * projection[row]
          entry = entry + 1
        }
        row = row + 1
      }
      column = 0
      while (column < 512) {
        let corrected = gradient[column] + 97 * estimate[column]
        estimate[column] = (quot(corrected, 37) + column * 17) % 251
        gradient[column] = 0
        column = column + 1
      }
      iteration = iteration + 1
    }
    column = 0
    while (column < 512) {
      digest = mix(digest, estimate[column])
      column = column + 1
    }
    row = 0
    while (row < 640) {
      digest = mix(digest, projection[row])
      row = row + 1
    }
    frame = frame + 1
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
