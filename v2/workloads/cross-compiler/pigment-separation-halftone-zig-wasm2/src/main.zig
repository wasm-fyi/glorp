var current_error: [100]i32 = @splat(0);
var next_error: [100]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&current_error, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Applies serpentine quantization and diffuses neighboring pigment errors across coarse scanned graphics.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var plate: i32 = 0;
  while (plate < 16) {
    resetWorkingSet();
    var pad: i32 = 0;
    var row: i32 = 0;
    while (row < 86) {
      pad = 0;
      while (pad < 100) {
        next_error[@intCast(pad)] = 0;
        pad = pad + 1;
      }
      var x: i32 = 0;
      var direction: i32 = 1;
      if (@rem(row, 2) == 1) {
        direction = (-1);
      }
      var density: i32 = 0;
      while (x < 96) {
        var col: i32 = x + 2;
        if (direction < 0) {
          col = 97 - x;
        }
        const target: i32 = 172 + @rem(((((103 * col) + (131 * row)) + (97 * plate)) + (col * row)), 682);
        const corrected: i32 = target + @divTrunc(current_error[@intCast(col)], 16);
        var dot_level: i32 = 0;
        if (corrected > 500) {
          dot_level = 1000;
          density = (density + 1) + @rem(col, 7);
        }
        const error_value: i32 = corrected - dot_level;
        current_error[@intCast((col + direction))] = current_error[@intCast((col + direction))] + (7 * error_value);
        next_error[@intCast((col - direction))] = next_error[@intCast((col - direction))] + (3 * error_value);
        next_error[@intCast(col)] = next_error[@intCast(col)] + (5 * error_value);
        next_error[@intCast((col + direction))] = next_error[@intCast((col + direction))] + error_value;
        x = x + 1;
      }
      pad = 0;
      while (pad < 100) {
        current_error[@intCast(pad)] = next_error[@intCast(pad)];
        pad = pad + 1;
      }
      digest = mix(digest, density);
      row = row + 1;
    }
    plate = plate + 1;
  }
  return digest;
}
