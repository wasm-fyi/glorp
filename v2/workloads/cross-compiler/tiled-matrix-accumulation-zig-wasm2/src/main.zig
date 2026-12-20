var left_map: [3072]i32 = @splat(0);
var right_map: [3072]i32 = @splat(0);
var product_map: [2304]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&product_map, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Multiplies signed sensor calibration matrices in blocked order and folds row totals and extrema.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var run_id: i32 = 0;
  while (run_id < 18) {
    var pos: i32 = 0;
    while (pos < 3072) {
      const row: i32 = @divTrunc(pos, 64);
      const col: i32 = @rem(pos, 64);
      left_map[@intCast(pos)] = @rem(((((47 * row) + (71 * col)) + ((@divTrunc(row, 7) * @divTrunc(col, 11)) * 31)) + (run_id * 19)), 117) - 57;
      right_map[@intCast(pos)] = @rem(((((71 * row) + (31 * col)) + ((@divTrunc(row, 9) * @divTrunc(col, 7)) * 19)) + (run_id * 31)), 117) - 57;
      pos = pos + 1;
    }
    resetWorkingSet();
    pos = 2304;
    var block_row: i32 = 0;
    while (block_row < 48) {
      var block_col: i32 = 0;
      while (block_col < 48) {
        var block_inner: i32 = 0;
        while (block_inner < 64) {
          var row: i32 = block_row;
          while (row < (block_row + 8)) {
            var col: i32 = block_col;
            while (col < (block_col + 8)) {
              var value: i32 = product_map[@intCast(((row * 48) + col))];
              var inner: i32 = block_inner;
              while (inner < (block_inner + 8)) {
                value = value + (left_map[@intCast(((row * 64) + inner))] * right_map[@intCast(((col * 64) + inner))]);
                inner = inner + 1;
              }
              product_map[@intCast(((row * 48) + col))] = value;
              col = col + 1;
            }
            row = row + 1;
          }
          block_inner = block_inner + 8;
        }
        block_col = block_col + 8;
      }
      block_row = block_row + 8;
    }
    var row: i32 = 0;
    while (row < 48) {
      var col: i32 = 0;
      var largest: i32 = 0;
      var accumulated: i32 = 0;
      while (col < 48) {
        var value: i32 = product_map[@intCast(((row * 48) + col))];
        accumulated = accumulated + value;
        if (value < 0) {
          value = 0 - value;
        }
        if (value > largest) {
          largest = value;
        }
        col = col + 1;
      }
      digest = mix(digest, largest);
      digest = mix(digest, (accumulated + 11000000));
      row = row + 1;
    }
    run_id = run_id + 1;
  }
  return digest;
}
