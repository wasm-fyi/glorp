var temperatures: [2304]i32 = @splat(0);
var next_temperature: [2304]i32 = @splat(0);
var conductivity: [2304]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Advances a two-material heat exchanger with a conservative stencil, inlet conditions and buffered time steps.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var experiment: i32 = 0;
  while (experiment < 18) {
    var cell: i32 = 0;
    while (cell < 2304) {
      const x: i32 = @rem(cell, 48);
      const y: i32 = @divTrunc(cell, 48);
      temperatures[@intCast(cell)] = 1150 + @rem((((x * 19) + (y * 31)) + (experiment * 37)), 630);
      conductivity[@intCast(cell)] = 1 + @rem(((@divTrunc(x, 7) * @divTrunc(y, 5)) + experiment), 4);
      cell = cell + 1;
    }
    var tick: i32 = 0;
    while (tick < 32) {
      cell = 0;
      while (cell < 2304) {
        const x: i32 = @rem(cell, 48);
        const y: i32 = @divTrunc(cell, 48);
        const here: i32 = temperatures[@intCast(cell)];
        var update: i32 = 0;
        if (x > 0) {
          const conduct: i32 = conductivity[@intCast(cell)] + conductivity[@intCast((cell - 1))];
          update = update + (conduct * (temperatures[@intCast((cell - 1))] - here));
        } else {
          update = update + (3 * (500 - here));
        }
        if (x < 47) {
          const conduct: i32 = conductivity[@intCast(cell)] + conductivity[@intCast((cell + 1))];
          update = update + (conduct * (temperatures[@intCast((cell + 1))] - here));
        } else {
          update = update + (3 * (800 - here));
        }
        if (y > 0) {
          const conduct: i32 = conductivity[@intCast(cell)] + conductivity[@intCast((cell - 48))];
          update = update + (conduct * (temperatures[@intCast((cell - 48))] - here));
        } else {
          update = update + (2 * ((3200 + @rem(((tick * experiment) + (x * 31)), 440)) - here));
        }
        if (y < 47) {
          const conduct: i32 = conductivity[@intCast(cell)] + conductivity[@intCast((cell + 48))];
          update = update + (conduct * (temperatures[@intCast((cell + 48))] - here));
        } else {
          update = update + (2 * ((2940 + @rem(((x * experiment) + (tick * 17)), 390)) - here));
        }
        next_temperature[@intCast(cell)] = here + @divTrunc(update, 40);
        cell = cell + 1;
      }
      @memcpy(@as([*]u8, @ptrCast(&temperatures))[0..@as(usize, @intCast(2304 * 4))], @as([*]u8, @ptrCast(&next_temperature))[0..@as(usize, @intCast(2304 * 4))]);
      cell = 2304;
      tick = tick + 1;
    }
    cell = 0;
    while (cell < 2304) {
      digest = mix(digest, temperatures[@intCast(cell)]);
      cell = cell + 1;
    }
    experiment = experiment + 1;
  }
  return digest;
}
