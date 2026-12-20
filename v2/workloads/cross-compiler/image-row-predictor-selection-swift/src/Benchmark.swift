private func mix(_ digest: Int, _ value: Int) -> Int {
    (digest * 31 + value) % 16777213
}

// Evaluates five lossless image row predictors, records residual choices, and reconstructs filtered scanlines.
private var original = InlineArray<4096, Int>(repeating: 0)
private var residuals = InlineArray<4096, Int>(repeating: 0)
private var restored = InlineArray<4096, Int>(repeating: 0)
private var modes = InlineArray<64, Int>(repeating: 0)
private func image_predictor(_ mode: Int, _ a: Int, _ b: Int, _ c: Int) -> Int {
  var value = 0
  if (mode == 1) {
    value = a
  } else if (mode == 2) {
    value = b
  } else if (mode == 3) {
    value = (a + b) / 2
  } else if (mode == 4) {
    var guess = a + b - c
    var da = guess - a
    var db = guess - b
    var dc = guess - c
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
@_cdecl("benchmark")
public func benchmark() -> Int {
  var digest = 17
  var frame = 0
  while (frame < 24) {
    var pixel = 0
    while (pixel < 4096) {
      var x = pixel % 64
      var y = pixel / 64
      var pattern = (x * 31 + y * 43 + (x / 9) * (y / 7) * 71 + frame * 41) % 256
      if ((x / 16 + y / 17 + frame) % 3 == 0) {
        pattern = (x * 13 + y * 7 + frame * 17) % 256
      }
      original[pixel] = pattern
      pixel = pixel + 1
    }
    var row = 0
    while (row < 64) {
      var mode = 0
      var chosen = 0
      var winning = 100000
      while (mode < 5) {
        var col = 0
        var cost = 0
        while col < 64 {
          var pixels = SIMD4<Int32>.zero
          var predictions = SIMD4<Int32>.zero
          for lane in 0..<4 {
            let x = col + lane
            let p = row * 64 + x
            let left = x == 0 ? 0 : original[p - 1]
            let top = row == 0 ? 0 : original[p - 64]
            let corner = x == 0 || row == 0 ? 0 : original[p - 65]
            pixels[lane] = Int32(original[p])
            predictions[lane] = Int32(image_predictor(mode, left, top, corner))
          }
          let wrapped = (pixels &- predictions) & SIMD4<Int32>(repeating: 255)
          let distance = wrapped.replacing(with: SIMD4<Int32>(repeating: 256) &- wrapped,
            where: wrapped .> SIMD4<Int32>(repeating: 127))
          cost += Int(distance.wrappedSum())
          col += 4
        }
        if (cost < winning) {
          winning = cost
          chosen = mode
        }
        mode = mode + 1
      }
      modes[row] = chosen
      digest = mix(digest, chosen)
      var col = 0
      while (col < 64) {
        pixel = row * 64 + col
        var a = 0
        var b = 0
        var c = 0
        if (col > 0) {
          a = original[pixel - 1]
        }
        if (row > 0) {
          b = original[pixel - 64]
          if (col > 0) {
            c = original[pixel - 65]
          }
        }
        var prediction = image_predictor(chosen, a, b, c)
        residuals[pixel] = (original[pixel] - prediction + 256) % 256
        col = col + 1
      }
      row = row + 1
    }
    pixel = 0
    while (pixel < 4096) {
      var a = 0
      var b = 0
      var c = 0
      if (pixel % 64 > 0) {
        a = restored[pixel - 1]
      }
      if (pixel >= 64) {
        b = restored[pixel - 64]
        if (pixel % 64 > 0) {
          c = restored[pixel - 65]
        }
      }
      var mode = modes[pixel / 64]
      var prediction = image_predictor(mode, a, b, c)
      restored[pixel] = (residuals[pixel] + prediction) % 256
      digest = mix(digest, restored[pixel])
      pixel = pixel + 1
    }
    frame = frame + 1
  }
  return digest
}
