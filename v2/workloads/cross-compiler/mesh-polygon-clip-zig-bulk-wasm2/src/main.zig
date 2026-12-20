var x_points: [12]i32 = @splat(0);
var y_points: [12]i32 = @splat(0);
var next_x: [12]i32 = @splat(0);
var next_y: [12]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Clips survey mesh triangles to map tiles and accumulates conserved signed polygon area.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var tile: i32 = 0;
  while (tile < 28) {
    var triangle: i32 = 0;
    while (triangle < 576) {
      var i: i32 = 0;
      while (i < 3) {
        x_points[@intCast(i)] = @rem(((((triangle * 173) + ((@divTrunc(triangle, 17) * i) * 31)) + (tile * 13)) + (i * 137)), 384);
        y_points[@intCast(i)] = @rem(((((triangle * 131) + ((@divTrunc(triangle, 19) * i) * 17)) + (tile * 43)) + (i * 163)), 384);
        i = i + 1;
      }
      var count: i32 = 3;
      var boundary: i32 = 0;
      while ((boundary < 4 and count > 0)) {
        var clips: i32 = 0;
        const axis: i32 = @rem(boundary, 2);
        var cutoff: i32 = 64;
        var direction: i32 = 1;
        if (boundary > 1) {
          cutoff = 320;
          direction = (-1);
        }
        i = 0;
        while (i < count) {
          const prior: i32 = @rem(((i + count) - 1), count);
          var a: i32 = x_points[@intCast(prior)];
          var b: i32 = x_points[@intCast(i)];
          var av: i32 = y_points[@intCast(prior)];
          var bv: i32 = y_points[@intCast(i)];
          if (axis == 1) {
            a = y_points[@intCast(prior)];
            b = y_points[@intCast(i)];
            av = x_points[@intCast(prior)];
            bv = x_points[@intCast(i)];
          }
          const low: i32 = (a - cutoff) * direction;
          const high: i32 = (b - cutoff) * direction;
          if (((low < 0 and high >= 0) or (low >= 0 and high < 0))) {
            const other: i32 = av + @divTrunc(((bv - av) * (cutoff - a)), (b - a));
            if (axis == 0) {
              next_x[@intCast(clips)] = cutoff;
              next_y[@intCast(clips)] = other;
            } else {
              next_x[@intCast(clips)] = other;
              next_y[@intCast(clips)] = cutoff;
            }
            clips = clips + 1;
          }
          if (high >= 0) {
            next_x[@intCast(clips)] = x_points[@intCast(i)];
            next_y[@intCast(clips)] = y_points[@intCast(i)];
            clips = clips + 1;
          }
          i = i + 1;
        }
        @memcpy(@as([*]u8, @ptrCast(&x_points))[0..@as(usize, @intCast(clips * 4))], @as([*]u8, @ptrCast(&next_x))[0..@as(usize, @intCast(clips * 4))]);
        @memcpy(@as([*]u8, @ptrCast(&y_points))[0..@as(usize, @intCast(clips * 4))], @as([*]u8, @ptrCast(&next_y))[0..@as(usize, @intCast(clips * 4))]);
        i = clips;
        count = clips;
        boundary = boundary + 1;
      }
      var signed_area: i32 = 0;
      i = 0;
      while (i < count) {
        const next_point: i32 = @rem((i + 1), count);
        signed_area = (signed_area + (x_points[@intCast(i)] * y_points[@intCast(next_point)])) - (x_points[@intCast(next_point)] * y_points[@intCast(i)]);
        i = i + 1;
      }
      if (signed_area < 0) {
        signed_area = 0 - signed_area;
      }
      digest = mix(digest, count);
      digest = mix(digest, signed_area);
      triangle = triangle + 1;
    }
    tile = tile + 1;
  }
  return digest;
}
