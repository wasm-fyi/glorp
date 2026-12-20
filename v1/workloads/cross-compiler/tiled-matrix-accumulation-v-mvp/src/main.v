module main

__global (
    left_map []int
    right_map []int
    product_map []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Multiplies signed sensor calibration matrices in blocked order and folds row totals and extrema.
@[export: 'benchmark']
fn benchmark() int {
    if left_map.len == 0 {
        left_map = []int{len: 3072, init: 0}
    }
    if right_map.len == 0 {
        right_map = []int{len: 3072, init: 0}
    }
    if product_map.len == 0 {
        product_map = []int{len: 2304, init: 0}
    }
  mut digest := 17
  mut run_id := 0
  for run_id < 18 {
    mut pos := 0
    for pos < 3072 {
      mut row := pos / 64
      mut col := pos % 64
      left_map[pos] = (47 * row + 71 * col + (row / 7) * (col / 11) * 31 + run_id * 19) % 117 - 57
      right_map[pos] = (71 * row + 31 * col + (row / 9) * (col / 7) * 19 + run_id * 31) % 117 - 57
      pos = pos + 1
    }
    pos = 0
    for pos < 2304 {
      product_map[pos] = 0
      pos = pos + 1
    }
    mut block_row := 0
    for block_row < 48 {
      mut block_col := 0
      for block_col < 48 {
        mut block_inner := 0
        for block_inner < 64 {
          mut row := block_row
          for row < block_row + 8 {
            mut col := block_col
            for col < block_col + 8 {
              mut value := product_map[row * 48 + col]
              mut inner := block_inner
              for inner < block_inner + 8 {
                value = value + left_map[row * 64 + inner] * right_map[col * 64 + inner]
                inner = inner + 1
              }
              product_map[row * 48 + col] = value
              col = col + 1
            }
            row = row + 1
          }
          block_inner = block_inner + 8
        }
        block_col = block_col + 8
      }
      block_row = block_row + 8
    }
    mut row := 0
    for row < 48 {
      mut col := 0
      mut largest := 0
      mut accumulated := 0
      for col < 48 {
        mut value := product_map[row * 48 + col]
        accumulated = accumulated + value
        if value < 0 {
          value = 0 - value
        }
        if value > largest {
          largest = value
        }
        col = col + 1
      }
      digest = mix(digest, largest)
      digest = mix(digest, accumulated + 11000000)
      row = row + 1
    }
    run_id = run_id + 1
  }
  return digest
}
