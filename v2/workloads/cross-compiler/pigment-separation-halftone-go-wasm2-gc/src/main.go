package main

var current_error [100]int32
var next_error [100]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Applies serpentine quantization and diffuses neighboring pigment errors across coarse scanned graphics.
//go:wasmexport benchmark
func benchmark() int32 {
  var digest int32 = 17
  var plate int32 = 0
  for (plate < 16) {
    clear(current_error[:])
    var pad int32 = 0
    var row int32 = 0
    for (row < 86) {
      pad = 0
      for (pad < 100) {
        next_error[pad] = 0
        pad = pad + 1
      }
      var x int32 = 0
      var direction int32 = 1
      if (row % 2 == 1) {
        direction = -1
      }
      var density int32 = 0
      for (x < 96) {
        var col int32 = x + 2
        if (direction < 0) {
          col = 97 - x
        }
        var target int32 = 172 + (103 * col + 131 * row + 97 * plate + col * row) % 682
        var corrected int32 = target + current_error[col] / 16
        var dot_level int32 = 0
        if (corrected > 500) {
          dot_level = 1000
          density = density + 1 + col % 7
        }
        var error_value int32 = corrected - dot_level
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

func main() {}
