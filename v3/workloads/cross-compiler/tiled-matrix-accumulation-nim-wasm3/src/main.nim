{.push checks: off.}

var left_map: array[3072, int32]
var right_map: array[3072, int32]
var product_map: array[2304, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Multiplies signed sensor calibration matrices in blocked order and folds row totals and extrema.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var run_id: int32 = 0
  while (run_id < 18):
    var pos: int32 = 0
    while (pos < 3072):
      var row: int32 = pos div 64
      var col: int32 = pos mod 64
      left_map[pos] = (47 * row + 71 * col + (row div 7) * (col div 11) * 31 + run_id * 19) mod 117 - 57
      right_map[pos] = (71 * row + 31 * col + (row div 9) * (col div 7) * 19 + run_id * 31) mod 117 - 57
      pos = pos + 1
    pos = 0
    while (pos < 2304):
      product_map[pos] = 0
      pos = pos + 1
    var block_row: int32 = 0
    while (block_row < 48):
      var block_col: int32 = 0
      while (block_col < 48):
        var block_inner: int32 = 0
        while (block_inner < 64):
          var row: int32 = block_row
          while (row < block_row + 8):
            var col: int32 = block_col
            while (col < block_col + 8):
              var value: int32 = product_map[row * 48 + col]
              var inner: int32 = block_inner
              while (inner < block_inner + 8):
                value = value + left_map[row * 64 + inner] * right_map[col * 64 + inner]
                inner = inner + 1
              product_map[row * 48 + col] = value
              col = col + 1
            row = row + 1
          block_inner = block_inner + 8
        block_col = block_col + 8
      block_row = block_row + 8
    var row: int32 = 0
    while (row < 48):
      var col: int32 = 0
      var largest: int32 = 0
      var accumulated: int32 = 0
      while (col < 48):
        var value: int32 = product_map[row * 48 + col]
        accumulated = accumulated + value
        if (value < 0):
          value = 0 - value
        if (value > largest):
          largest = value
        col = col + 1
      digest = mix(digest, largest)
      digest = mix(digest, accumulated + 11000000)
      row = row + 1
    run_id = run_id + 1
  return digest
