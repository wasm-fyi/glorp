function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Solves twenty diagonally dominant calibration systems with fixed-point Gauss-Seidel sweeps and residual checks.
const estimate = new Int32Array(new ArrayBuffer(4 * 288), 0, 288)
const target_signal = new Int32Array(new ArrayBuffer(4 * 288), 0, 288)
const diagonal = new Int32Array(new ArrayBuffer(4 * 288), 0, 288)

function __workloadChecksum() {
  let digest = 17
  let sweep_group = 0
  while (sweep_group < 20) {
    let cell = 0
    while (cell < 288) {
      target_signal[cell] = 900 + (cell * 193 + quot(cell, 19) * 37 + sweep_group * 79) % 2800
      diagonal[cell] = 15 + (cell * 11 + sweep_group) % 8
      estimate[cell] = 0
      cell = cell + 1
    }
    let pass_id = 0
    while (pass_id < 40) {
      cell = 0
      while (cell < 288) {
        let residual = 32 * target_signal[cell]
        if (cell % 24 > 0) {
          residual = residual + 2 * estimate[cell - 1]
        }
        if (cell % 24 < 23) {
          residual = residual + estimate[cell + 1]
        }
        if (cell >= 24) {
          residual = residual + 3 * estimate[cell - 24]
        }
        if (cell < 264) {
          residual = residual + 2 * estimate[cell + 24]
        }
        let coefficient = diagonal[cell]
        estimate[cell] = quot(residual, coefficient)
        cell = cell + 1
      }
      pass_id = pass_id + 1
    }
    cell = 0
    while (cell < 288) {
      let residual = 32 * target_signal[cell]
      if (cell % 24 > 0) {
        residual = residual + 2 * estimate[cell - 1]
      }
      if (cell % 24 < 23) {
        residual = residual + estimate[cell + 1]
      }
      if (cell >= 24) {
        residual = residual + 3 * estimate[cell - 24]
      }
      if (cell < 264) {
        residual = residual + 2 * estimate[cell + 24]
      }
      digest = mix(digest, estimate[cell])
      digest = mix(digest, residual - diagonal[cell] * estimate[cell] + 256)
      cell = cell + 1
    }
    sweep_group = sweep_group + 1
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
