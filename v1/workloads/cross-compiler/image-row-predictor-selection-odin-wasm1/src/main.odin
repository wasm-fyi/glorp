package main

original: [4096]i32
residuals: [4096]i32
restored: [4096]i32
modes: [64]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Evaluates five lossless image row predictors, records residual choices, and reconstructs filtered scanlines.
image_predictor :: proc "contextless" (mode: i32, a: i32, b: i32, c: i32) -> i32 {
  value: i32 = 0
  if (mode == 1) {
    value = a
  } else if (mode == 2) {
    value = b
  } else if (mode == 3) {
    value = (a + b) / 2
  } else if (mode == 4) {
    guess: i32 = a + b - c
    da: i32 = guess - a
    db: i32 = guess - b
    dc: i32 = guess - c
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
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  frame: i32 = 0
  for (frame < 24) {
    pixel: i32 = 0
    for (pixel < 4096) {
      x: i32 = pixel % 64
      y: i32 = pixel / 64
      pattern: i32 = (x * 31 + y * 43 + (x / 9) * (y / 7) * 71 + frame * 41) % 256
      if ((x / 16 + y / 17 + frame) % 3 == 0) {
        pattern = (x * 13 + y * 7 + frame * 17) % 256
      }
      original[pixel] = pattern
      pixel = pixel + 1
    }
    row: i32 = 0
    for (row < 64) {
      mode: i32 = 0
      chosen: i32 = 0
      winning: i32 = 100000
      for (mode < 5) {
        col: i32 = 0
        cost: i32 = 0
        for (col < 64) {
          pixel = row * 64 + col
          a: i32 = 0
          b: i32 = 0
          c: i32 = 0
          if (col > 0) {
            a = original[pixel - 1]
          }
          if (row > 0) {
            b = original[pixel - 64]
            if (col > 0) {
              c = original[pixel - 65]
            }
          }
          prediction: i32 = image_predictor(mode, a, b, c)
          error_value: i32 = (original[pixel] - prediction + 256) % 256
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
      col: i32 = 0
      for (col < 64) {
        pixel = row * 64 + col
        a: i32 = 0
        b: i32 = 0
        c: i32 = 0
        if (col > 0) {
          a = original[pixel - 1]
        }
        if (row > 0) {
          b = original[pixel - 64]
          if (col > 0) {
            c = original[pixel - 65]
          }
        }
        prediction: i32 = image_predictor(chosen, a, b, c)
        residuals[pixel] = (original[pixel] - prediction + 256) % 256
        col = col + 1
      }
      row = row + 1
    }
    pixel = 0
    for (pixel < 4096) {
      a: i32 = 0
      b: i32 = 0
      c: i32 = 0
      if (pixel % 64 > 0) {
        a = restored[pixel - 1]
      }
      if (pixel >= 64) {
        b = restored[pixel - 64]
        if (pixel % 64 > 0) {
          c = restored[pixel - 65]
        }
      }
      mode: i32 = modes[pixel / 64]
      prediction: i32 = image_predictor(mode, a, b, c)
      restored[pixel] = (residuals[pixel] + prediction) % 256
      digest = mix(digest, restored[pixel])
      pixel = pixel + 1
    }
    frame = frame + 1
  }
  return digest
}
