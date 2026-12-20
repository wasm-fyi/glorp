private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Applies serpentine quantization and diffuses neighboring pigment errors across coarse scanned graphics.
private var current_error = InlineArray<100, Int32>(repeating: 0)
private var next_error = InlineArray<100, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var plate: Int32 = 0
  while (plate < 16) {
    var pad: Int32 = 0
    while (pad < 100) {
      current_error[Int(pad)] = 0
      pad = pad + 1
    }
    var row: Int32 = 0
    while (row < 86) {
      pad = 0
      while (pad < 100) {
        next_error[Int(pad)] = 0
        pad = pad + 1
      }
      var x: Int32 = 0
      var direction: Int32 = 1
      if (row % 2 == 1) {
        direction = -1
      }
      var density: Int32 = 0
      while (x < 96) {
        var col: Int32 = x + 2
        if (direction < 0) {
          col = 97 - x
        }
        var target: Int32 = 172 + (103 * col + 131 * row + 97 * plate + col * row) % 682
        var corrected: Int32 = target + current_error[Int(col)] / 16
        var dot_level: Int32 = 0
        if (corrected > 500) {
          dot_level = 1000
          density = density + 1 + col % 7
        }
        var error_value: Int32 = corrected - dot_level
        current_error[Int(col + direction)] = current_error[Int(col + direction)] + 7 * error_value
        next_error[Int(col - direction)] = next_error[Int(col - direction)] + 3 * error_value
        next_error[Int(col)] = next_error[Int(col)] + 5 * error_value
        next_error[Int(col + direction)] = next_error[Int(col + direction)] + error_value
        x = x + 1
      }
      pad = 0
      while (pad < 100) {
        current_error[Int(pad)] = next_error[Int(pad)]
        pad = pad + 1
      }
      digest = mix(digest, density)
      row = row + 1
    }
    plate = plate + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
