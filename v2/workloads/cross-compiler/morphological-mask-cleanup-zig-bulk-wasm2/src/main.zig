var coverage_mask: [4096]i32 = @splat(0);
var pending_mask: [4096]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Removes speckle and bridges small gaps in binary coverage masks with alternating cross stencils.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var frame: i32 = 0;
  while (frame < 25) {
    var pixel: i32 = 0;
    while (pixel < 4096) {
      const x: i32 = @rem(pixel, 64);
      const y: i32 = @divTrunc(pixel, 64);
      const footprint: i32 = @rem(((((@divTrunc(x, 9) * @divTrunc(y, 7)) + (frame * @divTrunc(y, 11))) + (x * 3)) + (y * 5)), 47);
      var assigned: i32 = 0;
      if ((footprint < 18 or (@rem(((x + y) + frame), 16) < 10 and @rem(((x + (3 * y)) + frame), 37) < 25))) {
        assigned = 1;
      }
      if (@rem((((x * 13) + (y * 19)) + (frame * 17)), 61) < 4) {
        assigned = 1 - assigned;
      }
      coverage_mask[@intCast(pixel)] = assigned;
      pixel = pixel + 1;
    }
    var phase: i32 = 0;
    while (phase < 4) {
      pixel = 0;
      while (pixel < 4096) {
        var count: i32 = coverage_mask[@intCast(pixel)];
        if (@rem(pixel, 64) > 0) {
          count = count + coverage_mask[@intCast((pixel - 1))];
        }
        if (@rem(pixel, 64) < 63) {
          count = count + coverage_mask[@intCast((pixel + 1))];
        }
        if (pixel >= 64) {
          count = count + coverage_mask[@intCast((pixel - 64))];
        }
        if (pixel < 4032) {
          count = count + coverage_mask[@intCast((pixel + 64))];
        }
        var assigned: i32 = 0;
        if ((phase == 0 or phase == 3)) {
          if (count == 5) {
            assigned = 1;
          }
        } else {
          if (count > 0) {
            assigned = 1;
          }
        }
        pending_mask[@intCast(pixel)] = assigned;
        pixel = pixel + 1;
      }
      @memcpy(@as([*]u8, @ptrCast(&coverage_mask))[0..@as(usize, @intCast(4096 * 4))], @as([*]u8, @ptrCast(&pending_mask))[0..@as(usize, @intCast(4096 * 4))]);
      pixel = 4096;
      phase = phase + 1;
    }
    var y: i32 = 0;
    while (y < 64) {
      var x: i32 = 0;
      var runs: i32 = 0;
      var prev: i32 = 0;
      var pixels: i32 = 0;
      while (x < 64) {
        const value: i32 = coverage_mask[@intCast(((y * 64) + x))];
        if (value > prev) {
          runs = runs + 1;
        }
        pixels = pixels + value;
        prev = value;
        x = x + 1;
      }
      digest = mix(digest, ((65 * runs) + pixels));
      y = y + 1;
    }
    frame = frame + 1;
  }
  return digest;
}
