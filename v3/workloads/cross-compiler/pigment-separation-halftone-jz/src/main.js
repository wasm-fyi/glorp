function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Applies serpentine quantization and diffuses neighboring pigment errors across coarse scanned graphics.
const current_error = new Int32Array(new ArrayBuffer(4 * 100), 0, 100)
const next_error = new Int32Array(new ArrayBuffer(4 * 100), 0, 100)

function __workloadChecksum() {
  let digest = 17
  let plate = 0
  while (plate < 16) {
    let pad = 0
    while (pad < 100) {
      current_error[pad] = 0
      pad = pad + 1
    }
    let row = 0
    while (row < 86) {
      pad = 0
      while (pad < 100) {
        next_error[pad] = 0
        pad = pad + 1
      }
      let x = 0
      let direction = 1
      if (row % 2 == 1) {
        direction = -1
      }
      let density = 0
      while (x < 96) {
        let col = x + 2
        if (direction < 0) {
          col = 97 - x
        }
        let target = 172 + (103 * col + 131 * row + 97 * plate + col * row) % 682
        let corrected = target + quot(current_error[col], 16)
        let dot_level = 0
        if (corrected > 500) {
          dot_level = 1000
          density = density + 1 + col % 7
        }
        let error_value = corrected - dot_level
        current_error[col + direction] = current_error[col + direction] + 7 * error_value
        next_error[col - direction] = next_error[col - direction] + 3 * error_value
        next_error[col] = next_error[col] + 5 * error_value
        next_error[col + direction] = next_error[col + direction] + error_value
        x = x + 1
      }
      pad = 0
      while (pad < 100) {
        current_error[pad] = next_error[pad]
        pad = pad + 1
      }
      digest = mix(digest, density)
      row = row + 1
    }
    plate = plate + 1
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
