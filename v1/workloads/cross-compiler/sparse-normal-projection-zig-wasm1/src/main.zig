var column_index: [5120]i32 = @splat(0);
var matrix_entry: [5120]i32 = @splat(0);
var row_starts: [641]i32 = @splat(0);
var projection: [640]i32 = @splat(0);
var estimate: [512]i32 = @splat(0);
var gradient: [512]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Applies sparse normal equations with row weights and regularization to successive reconstruction frames.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var frame: i32 = 0;
  while (frame < 18) {
    var row: i32 = 0;
    var used: i32 = 0;
    while (row < 640) {
      row_starts[@intCast(row)] = used;
      const count: i32 = 2 + @rem(((row * 19) + (frame * 11)), 7);
      var entry: i32 = 0;
      while (entry < count) {
        column_index[@intCast(used)] = @rem((((row * 17) + ((entry * entry) * 23)) + (frame * 7)), 512);
        matrix_entry[@intCast(used)] = 1 + @rem((((row * 13) + (entry * 29)) + frame), 11);
        used = used + 1;
        entry = entry + 1;
      }
      projection[@intCast(row)] = 0;
      row = row + 1;
    }
    row_starts[@intCast(640)] = used;
    var column: i32 = 0;
    while (column < 512) {
      estimate[@intCast(column)] = @rem(((column * 97) + (frame * 19)), 251);
      gradient[@intCast(column)] = 0;
      column = column + 1;
    }
    var iteration: i32 = 0;
    while (iteration < 24) {
      row = 0;
      while (row < 640) {
        var entry: i32 = row_starts[@intCast(row)];
        const end_row: i32 = row_starts[@intCast((row + 1))];
        var s: i32 = 0;
        while (entry < end_row) {
          column = column_index[@intCast(entry)];
          s = s + (matrix_entry[@intCast(entry)] * estimate[@intCast(column)]);
          entry = entry + 1;
        }
        projection[@intCast(row)] = s * (1 + @rem(row, 5));
        row = row + 1;
      }
      row = 0;
      while (row < 640) {
        var entry: i32 = row_starts[@intCast(row)];
        const end_row: i32 = row_starts[@intCast((row + 1))];
        while (entry < end_row) {
          column = column_index[@intCast(entry)];
          gradient[@intCast(column)] = gradient[@intCast(column)] + (matrix_entry[@intCast(entry)] * projection[@intCast(row)]);
          entry = entry + 1;
        }
        row = row + 1;
      }
      column = 0;
      while (column < 512) {
        const corrected: i32 = gradient[@intCast(column)] + (97 * estimate[@intCast(column)]);
        estimate[@intCast(column)] = @rem((@divTrunc(corrected, 37) + (column * 17)), 251);
        gradient[@intCast(column)] = 0;
        column = column + 1;
      }
      iteration = iteration + 1;
    }
    column = 0;
    while (column < 512) {
      digest = mix(digest, estimate[@intCast(column)]);
      column = column + 1;
    }
    row = 0;
    while (row < 640) {
      digest = mix(digest, projection[@intCast(row)]);
      row = row + 1;
    }
    frame = frame + 1;
  }
  return digest;
}
