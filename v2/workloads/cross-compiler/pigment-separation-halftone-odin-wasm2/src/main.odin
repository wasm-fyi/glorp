package main

current_error: [100]i32
next_error: [100]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Applies serpentine quantization and diffuses neighboring pigment errors across coarse scanned graphics.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  plate: i32 = 0
  for (plate < 16) {
    current_error = {}
    pad: i32 = 0
    row: i32 = 0
    for (row < 86) {
      pad = 0
      for (pad < 100) {
        next_error[pad] = 0
        pad = pad + 1
      }
      x: i32 = 0
      direction: i32 = 1
      if (row % 2 == 1) {
        direction = -1
      }
      density: i32 = 0
      for (x < 96) {
        col: i32 = x + 2
        if (direction < 0) {
          col = 97 - x
        }
        target: i32 = 172 + (103 * col + 131 * row + 97 * plate + col * row) % 682
        corrected: i32 = target + current_error[col] / 16
        dot_level: i32 = 0
        if (corrected > 500) {
          dot_level = 1000
          density = density + 1 + col % 7
        }
        error_value: i32 = corrected - dot_level
        current_error[col + direction] = current_error[col + direction] + 7 * error_value
        next_error[col - direction] = next_error[col - direction] + 3 * error_value
        next_error[col] = next_error[col] + 5 * error_value
        next_error[col + direction] = next_error[col + direction] + error_value
        x = x + 1
      }
      pad = 0
      for (pad < 100) {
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
