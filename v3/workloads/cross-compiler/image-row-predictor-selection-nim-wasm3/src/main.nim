{.push checks: off.}

var original: array[4096, int32]
var residuals: array[4096, int32]
var restored: array[4096, int32]
var modes: array[64, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Evaluates five lossless image row predictors, records residual choices, and reconstructs filtered scanlines.

proc image_predictor(mode: int32, a: int32, b: int32, c: int32): int32 =
  var value: int32 = 0
  if (mode == 1):
    value = a
  elif (mode == 2):
    value = b
  elif (mode == 3):
    value = (a + b) div 2
  elif (mode == 4):
    var guess: int32 = a + b - c
    var da: int32 = guess - a
    var db: int32 = guess - b
    var dc: int32 = guess - c
    if (da < 0):
      da = 0 - da
    if (db < 0):
      db = 0 - db
    if (dc < 0):
      dc = 0 - dc
    value = c
    if (da <= db and da <= dc):
      value = a
    elif (db <= dc):
      value = b
  return value

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var frame: int32 = 0
  while (frame < 24):
    var pixel: int32 = 0
    while (pixel < 4096):
      var x: int32 = pixel mod 64
      var y: int32 = pixel div 64
      var pattern: int32 = (x * 31 + y * 43 + (x div 9) * (y div 7) * 71 + frame * 41) mod 256
      if ((x div 16 + y div 17 + frame) mod 3 == 0):
        pattern = (x * 13 + y * 7 + frame * 17) mod 256
      original[pixel] = pattern
      pixel = pixel + 1
    var row: int32 = 0
    while (row < 64):
      var mode: int32 = 0
      var chosen: int32 = 0
      var winning: int32 = 100000
      while (mode < 5):
        var col: int32 = 0
        var cost: int32 = 0
        while (col < 64):
          pixel = row * 64 + col
          var a: int32 = 0
          var b: int32 = 0
          var c: int32 = 0
          if (col > 0):
            a = original[pixel - 1]
          if (row > 0):
            b = original[pixel - 64]
            if (col > 0):
              c = original[pixel - 65]
          var prediction: int32 = image_predictor(mode, a, b, c)
          var error_value: int32 = (original[pixel] - prediction + 256) mod 256
          if (error_value > 127):
            error_value = 256 - error_value
          cost = cost + error_value
          col = col + 1
        if (cost < winning):
          winning = cost
          chosen = mode
        mode = mode + 1
      modes[row] = chosen
      digest = mix(digest, chosen)
      var col: int32 = 0
      while (col < 64):
        pixel = row * 64 + col
        var a: int32 = 0
        var b: int32 = 0
        var c: int32 = 0
        if (col > 0):
          a = original[pixel - 1]
        if (row > 0):
          b = original[pixel - 64]
          if (col > 0):
            c = original[pixel - 65]
        var prediction: int32 = image_predictor(chosen, a, b, c)
        residuals[pixel] = (original[pixel] - prediction + 256) mod 256
        col = col + 1
      row = row + 1
    pixel = 0
    while (pixel < 4096):
      var a: int32 = 0
      var b: int32 = 0
      var c: int32 = 0
      if (pixel mod 64 > 0):
        a = restored[pixel - 1]
      if (pixel >= 64):
        b = restored[pixel - 64]
        if (pixel mod 64 > 0):
          c = restored[pixel - 65]
      var mode: int32 = modes[pixel div 64]
      var prediction: int32 = image_predictor(mode, a, b, c)
      restored[pixel] = (residuals[pixel] + prediction) mod 256
      digest = mix(digest, restored[pixel])
      pixel = pixel + 1
    frame = frame + 1
  return digest
