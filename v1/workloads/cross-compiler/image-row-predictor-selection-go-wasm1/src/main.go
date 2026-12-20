package main

var original [4096]int32
var residuals [4096]int32
var restored [4096]int32
var modes [64]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Evaluates five lossless image row predictors, records residual choices, and reconstructs filtered scanlines.
func image_predictor(mode int32, a int32, b int32, c int32) int32 {
  var value int32 = 0
  if (mode == 1) {
    value = a
  } else if (mode == 2) {
    value = b
  } else if (mode == 3) {
    value = (a + b) / 2
  } else if (mode == 4) {
    var guess int32 = a + b - c
    var da int32 = guess - a
    var db int32 = guess - b
    var dc int32 = guess - c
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
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var frame int32 = 0
  for (frame < 24) {
    var pixel int32 = 0
    for (pixel < 4096) {
      var x int32 = pixel % 64
      var y int32 = pixel / 64
      var pattern int32 = (x * 31 + y * 43 + (x / 9) * (y / 7) * 71 + frame * 41) % 256
      if ((x / 16 + y / 17 + frame) % 3 == 0) {
        pattern = (x * 13 + y * 7 + frame * 17) % 256
      }
      original[pixel] = pattern
      pixel = pixel + 1
    }
    var row int32 = 0
    for (row < 64) {
      var mode int32 = 0
      var chosen int32 = 0
      var winning int32 = 100000
      for (mode < 5) {
        var col int32 = 0
        var cost int32 = 0
        for (col < 64) {
          pixel = row * 64 + col
          var a int32 = 0
          var b int32 = 0
          var c int32 = 0
          if (col > 0) {
            a = original[pixel - 1]
          }
          if (row > 0) {
            b = original[pixel - 64]
            if (col > 0) {
              c = original[pixel - 65]
            }
          }
          var prediction int32 = image_predictor(mode, a, b, c)
          var error_value int32 = (original[pixel] - prediction + 256) % 256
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
      var col int32 = 0
      for (col < 64) {
        pixel = row * 64 + col
        var a int32 = 0
        var b int32 = 0
        var c int32 = 0
        if (col > 0) {
          a = original[pixel - 1]
        }
        if (row > 0) {
          b = original[pixel - 64]
          if (col > 0) {
            c = original[pixel - 65]
          }
        }
        var prediction int32 = image_predictor(chosen, a, b, c)
        residuals[pixel] = (original[pixel] - prediction + 256) % 256
        col = col + 1
      }
      row = row + 1
    }
    pixel = 0
    for (pixel < 4096) {
      var a int32 = 0
      var b int32 = 0
      var c int32 = 0
      if (pixel % 64 > 0) {
        a = restored[pixel - 1]
      }
      if (pixel >= 64) {
        b = restored[pixel - 64]
        if (pixel % 64 > 0) {
          c = restored[pixel - 65]
        }
      }
      var mode int32 = modes[pixel / 64]
      var prediction int32 = image_predictor(mode, a, b, c)
      restored[pixel] = (residuals[pixel] + prediction) % 256
      digest = mix(digest, restored[pixel])
      pixel = pixel + 1
    }
    frame = frame + 1
  }
  return digest
}

func main() {}
