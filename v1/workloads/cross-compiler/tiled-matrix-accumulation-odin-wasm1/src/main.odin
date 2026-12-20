package main

left_map: [3072]i32
right_map: [3072]i32
product_map: [2304]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Multiplies signed sensor calibration matrices in blocked order and folds row totals and extrema.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  run_id: i32 = 0
  for (run_id < 18) {
    pos: i32 = 0
    for (pos < 3072) {
      row: i32 = pos / 64
      col: i32 = pos % 64
      left_map[pos] = (47 * row + 71 * col + (row / 7) * (col / 11) * 31 + run_id * 19) % 117 - 57
      right_map[pos] = (71 * row + 31 * col + (row / 9) * (col / 7) * 19 + run_id * 31) % 117 - 57
      pos = pos + 1
    }
    pos = 0
    for (pos < 2304) {
      product_map[pos] = 0
      pos = pos + 1
    }
    block_row: i32 = 0
    for (block_row < 48) {
      block_col: i32 = 0
      for (block_col < 48) {
        block_inner: i32 = 0
        for (block_inner < 64) {
          row: i32 = block_row
          for (row < block_row + 8) {
            col: i32 = block_col
            for (col < block_col + 8) {
              value: i32 = product_map[row * 48 + col]
              inner: i32 = block_inner
              for (inner < block_inner + 8) {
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
    row: i32 = 0
    for (row < 48) {
      col: i32 = 0
      largest: i32 = 0
      accumulated: i32 = 0
      for (col < 48) {
        value: i32 = product_map[row * 48 + col]
        accumulated = accumulated + value
        if (value < 0) {
          value = 0 - value
        }
        if (value > largest) {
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
