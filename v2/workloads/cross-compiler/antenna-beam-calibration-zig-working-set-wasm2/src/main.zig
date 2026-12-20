var estimate: [288]i32 = @splat(0);
var target_signal: [288]i32 = @splat(0);
var diagonal: [288]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Solves twenty diagonally dominant calibration systems with fixed-point Gauss-Seidel sweeps and residual checks.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var sweep_group: i32 = 0;
  while (sweep_group < 20) {
    @memset(@as([*]u8, @ptrCast(&estimate))[0..@as(usize, @intCast(288 * 4))], 0);
    var cell: i32 = 0;
    while (cell < 288) {
      target_signal[@intCast(cell)] = 900 + @rem((((cell * 193) + (@divTrunc(cell, 19) * 37)) + (sweep_group * 79)), 2800);
      diagonal[@intCast(cell)] = 15 + @rem(((cell * 11) + sweep_group), 8);
      cell = cell + 1;
    }
    var pass_id: i32 = 0;
    while (pass_id < 40) {
      cell = 0;
      while (cell < 288) {
        var residual: i32 = 32 * target_signal[@intCast(cell)];
        if (@rem(cell, 24) > 0) {
          residual = residual + (2 * estimate[@intCast((cell - 1))]);
        }
        if (@rem(cell, 24) < 23) {
          residual = residual + estimate[@intCast((cell + 1))];
        }
        if (cell >= 24) {
          residual = residual + (3 * estimate[@intCast((cell - 24))]);
        }
        if (cell < 264) {
          residual = residual + (2 * estimate[@intCast((cell + 24))]);
        }
        const coefficient: i32 = diagonal[@intCast(cell)];
        estimate[@intCast(cell)] = @divTrunc(residual, coefficient);
        cell = cell + 1;
      }
      pass_id = pass_id + 1;
    }
    cell = 0;
    while (cell < 288) {
      var residual: i32 = 32 * target_signal[@intCast(cell)];
      if (@rem(cell, 24) > 0) {
        residual = residual + (2 * estimate[@intCast((cell - 1))]);
      }
      if (@rem(cell, 24) < 23) {
        residual = residual + estimate[@intCast((cell + 1))];
      }
      if (cell >= 24) {
        residual = residual + (3 * estimate[@intCast((cell - 24))]);
      }
      if (cell < 264) {
        residual = residual + (2 * estimate[@intCast((cell + 24))]);
      }
      digest = mix(digest, estimate[@intCast(cell)]);
      digest = mix(digest, ((residual - (diagonal[@intCast(cell)] * estimate[@intCast(cell)])) + 256));
      cell = cell + 1;
    }
    sweep_group = sweep_group + 1;
  }
  return digest;
}
