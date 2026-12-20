module main

__global (
    original []int
    residuals []int
    restored []int
    modes []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Evaluates five lossless image row predictors, records residual choices, and reconstructs filtered scanlines.
fn image_predictor(mode int, a int, b int, c int) int {
  mut value := 0
  if mode == 1 {
    value = a
  } else if mode == 2 {
    value = b
  } else if mode == 3 {
    value = (a + b) / 2
  } else if mode == 4 {
    mut guess := a + b - c
    mut da := guess - a
    mut db := guess - b
    mut dc := guess - c
    if da < 0 {
      da = 0 - da
    }
    if db < 0 {
      db = 0 - db
    }
    if dc < 0 {
      dc = 0 - dc
    }
    value = c
    if da <= db && da <= dc {
      value = a
    } else if db <= dc {
      value = b
    }
  }
  return value
}
@[export: 'benchmark']
fn benchmark() int {
    if original.len == 0 {
        original = []int{len: 4096, init: 0}
    }
    if residuals.len == 0 {
        residuals = []int{len: 4096, init: 0}
    }
    if restored.len == 0 {
        restored = []int{len: 4096, init: 0}
    }
    if modes.len == 0 {
        modes = []int{len: 64, init: 0}
    }
  mut digest := 17
  mut frame := 0
  for frame < 24 {
    mut pixel := 0
    for pixel < 4096 {
      mut x := pixel % 64
      mut y := pixel / 64
      mut pattern := (x * 31 + y * 43 + (x / 9) * (y / 7) * 71 + frame * 41) % 256
      if (x / 16 + y / 17 + frame) % 3 == 0 {
        pattern = (x * 13 + y * 7 + frame * 17) % 256
      }
      original[pixel] = pattern
      pixel = pixel + 1
    }
    mut row := 0
    for row < 64 {
      mut mode := 0
      mut chosen := 0
      mut winning := 100000
      for mode < 5 {
        mut col := 0
        mut cost := 0
        for col < 64 {
          pixel = row * 64 + col
          mut a := 0
          mut b := 0
          mut c := 0
          if col > 0 {
            a = original[pixel - 1]
          }
          if row > 0 {
            b = original[pixel - 64]
            if col > 0 {
              c = original[pixel - 65]
            }
          }
          mut prediction := image_predictor(mode, a, b, c)
          mut error_value := (original[pixel] - prediction + 256) % 256
          if error_value > 127 {
            error_value = 256 - error_value
          }
          cost = cost + error_value
          col = col + 1
        }
        if cost < winning {
          winning = cost
          chosen = mode
        }
        mode = mode + 1
      }
      modes[row] = chosen
      digest = mix(digest, chosen)
      mut col := 0
      for col < 64 {
        pixel = row * 64 + col
        mut a := 0
        mut b := 0
        mut c := 0
        if col > 0 {
          a = original[pixel - 1]
        }
        if row > 0 {
          b = original[pixel - 64]
          if col > 0 {
            c = original[pixel - 65]
          }
        }
        mut prediction := image_predictor(chosen, a, b, c)
        residuals[pixel] = (original[pixel] - prediction + 256) % 256
        col = col + 1
      }
      row = row + 1
    }
    pixel = 0
    for pixel < 4096 {
      mut a := 0
      mut b := 0
      mut c := 0
      if pixel % 64 > 0 {
        a = restored[pixel - 1]
      }
      if pixel >= 64 {
        b = restored[pixel - 64]
        if pixel % 64 > 0 {
          c = restored[pixel - 65]
        }
      }
      mut mode := modes[pixel / 64]
      mut prediction := image_predictor(mode, a, b, c)
      restored[pixel] = (residuals[pixel] + prediction) % 256
      digest = mix(digest, restored[pixel])
      pixel = pixel + 1
    }
    frame = frame + 1
  }
  return digest
}
