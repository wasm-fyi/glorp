function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Evaluates five lossless image row predictors, records residual choices, and reconstructs filtered scanlines.
const original = new Int32Array(new ArrayBuffer(4 * 4096), 0, 4096)
const residuals = new Int32Array(new ArrayBuffer(4 * 4096), 0, 4096)
const restored = new Int32Array(new ArrayBuffer(4 * 4096), 0, 4096)
const modes = new Int32Array(new ArrayBuffer(4 * 64), 0, 64)
function image_predictor(mode, a, b, c) {
  let value = 0
  if (mode == 1) {
    value = a
  } else if (mode == 2) {
    value = b
  } else if (mode == 3) {
    value = quot(a + b, 2)
  } else if (mode == 4) {
    let guess = a + b - c
    let da = guess - a
    let db = guess - b
    let dc = guess - c
    if (da < 0) {
      da = 0 - da
    }
    if (db < 0) {
      db = 0 - db
    }
    if (dc < 0) {
      dc = 0 - dc
    }
    value = c
    if (da <= db && da <= dc) {
      value = a
    } else if (db <= dc) {
      value = b
    }
  }
  return value
}

function __workloadChecksum() {
  let digest = 17
  let frame = 0
  while (frame < 24) {
    let pixel = 0
    while (pixel < 4096) {
      let x = pixel % 64
      let y = quot(pixel, 64)
      let pattern = (x * 31 + y * 43 + quot(x, 9) * quot(y, 7) * 71 + frame * 41) % 256
      if ((quot(x, 16) + quot(y, 17) + frame) % 3 == 0) {
        pattern = (x * 13 + y * 7 + frame * 17) % 256
      }
      original[pixel] = pattern
      pixel = pixel + 1
    }
    let row = 0
    while (row < 64) {
      let mode = 0
      let chosen = 0
      let winning = 100000
      while (mode < 5) {
        let col = 0
        let cost = 0
        while (col < 64) {
          pixel = row * 64 + col
          let a = 0
          let b = 0
          let c = 0
          if (col > 0) {
            a = original[pixel - 1]
          }
          if (row > 0) {
            b = original[pixel - 64]
            if (col > 0) {
              c = original[pixel - 65]
            }
          }
          let prediction = image_predictor(mode, a, b, c)
          let error_value = (original[pixel] - prediction + 256) % 256
          if (error_value > 127) {
            error_value = 256 - error_value
          }
          cost = cost + error_value
          col = col + 1
        }
        if (cost < winning) {
          winning = cost
          chosen = mode
        }
        mode = mode + 1
      }
      modes[row] = chosen
      digest = mix(digest, chosen)
      let col = 0
      while (col < 64) {
        pixel = row * 64 + col
        let a = 0
        let b = 0
        let c = 0
        if (col > 0) {
          a = original[pixel - 1]
        }
        if (row > 0) {
          b = original[pixel - 64]
          if (col > 0) {
            c = original[pixel - 65]
          }
        }
        let prediction = image_predictor(chosen, a, b, c)
        residuals[pixel] = (original[pixel] - prediction + 256) % 256
        col = col + 1
      }
      row = row + 1
    }
    pixel = 0
    while (pixel < 4096) {
      let a = 0
      let b = 0
      let c = 0
      if (pixel % 64 > 0) {
        a = restored[pixel - 1]
      }
      if (pixel >= 64) {
        b = restored[pixel - 64]
        if (pixel % 64 > 0) {
          c = restored[pixel - 65]
        }
      }
      let mode = modes[quot(pixel, 64)]
      let prediction = image_predictor(mode, a, b, c)
      restored[pixel] = (residuals[pixel] + prediction) % 256
      digest = mix(digest, restored[pixel])
      pixel = pixel + 1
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
