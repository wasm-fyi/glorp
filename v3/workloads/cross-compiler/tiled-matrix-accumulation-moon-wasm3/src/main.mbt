// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Multiplies signed sensor calibration matrices in blocked order and folds row totals and extrema.
///|
pub fn benchmark() -> Int {
  let left_map : FixedArray[Int] = FixedArray::make(3072, 0)
  let right_map : FixedArray[Int] = FixedArray::make(3072, 0)
  let product_map : FixedArray[Int] = FixedArray::make(2304, 0)
  let mut digest = 17
  let mut run_id = 0
  while (run_id < 18) {
    let mut pos = 0
    while (pos < 3072) {
      let row = pos / 64
      let col = pos % 64
      left_map[pos] = (47 * row + 71 * col + (row / 7) * (col / 11) * 31 + run_id * 19) % 117 - 57
      right_map[pos] = (71 * row + 31 * col + (row / 9) * (col / 7) * 19 + run_id * 31) % 117 - 57
      pos = pos + 1
    }
    pos = 0
    while (pos < 2304) {
      product_map[pos] = 0
      pos = pos + 1
    }
    let mut block_row = 0
    while (block_row < 48) {
      let mut block_col = 0
      while (block_col < 48) {
        let mut block_inner = 0
        while (block_inner < 64) {
          let mut row = block_row
          while (row < block_row + 8) {
            let mut col = block_col
            while (col < block_col + 8) {
              let mut value = product_map[row * 48 + col]
              let mut inner = block_inner
              while (inner < block_inner + 8) {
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
    let mut row = 0
    while (row < 48) {
      let mut col = 0
      let mut largest = 0
      let mut accumulated = 0
      while (col < 48) {
        let mut value = product_map[row * 48 + col]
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
