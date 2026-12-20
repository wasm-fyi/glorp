module main

__global (
    current_error []int
    next_error []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Applies serpentine quantization and diffuses neighboring pigment errors across coarse scanned graphics.
@[export: 'benchmark']
fn benchmark() int {
    if current_error.len == 0 {
        current_error = []int{len: 100, init: 0}
    }
    if next_error.len == 0 {
        next_error = []int{len: 100, init: 0}
    }
  mut digest := 17
  mut plate := 0
  for plate < 16 {
    mut pad := 0
    for pad < 100 {
      current_error[pad] = 0
      pad = pad + 1
    }
    mut row := 0
    for row < 86 {
      pad = 0
      for pad < 100 {
        next_error[pad] = 0
        pad = pad + 1
      }
      mut x := 0
      mut direction := 1
      if row % 2 == 1 {
        direction = -1
      }
      mut density := 0
      for x < 96 {
        mut col := x + 2
        if direction < 0 {
          col = 97 - x
        }
        mut target := 172 + (103 * col + 131 * row + 97 * plate + col * row) % 682
        mut corrected := target + current_error[col] / 16
        mut dot_level := 0
        if corrected > 500 {
          dot_level = 1000
          density = density + 1 + col % 7
        }
        mut error_value := corrected - dot_level
        current_error[col + direction] = current_error[col + direction] + 7 * error_value
        next_error[col - direction] = next_error[col - direction] + 3 * error_value
        next_error[col] = next_error[col] + 5 * error_value
        next_error[col + direction] = next_error[col + direction] + error_value
        x = x + 1
      }
      pad = 0
      for pad < 100 {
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
