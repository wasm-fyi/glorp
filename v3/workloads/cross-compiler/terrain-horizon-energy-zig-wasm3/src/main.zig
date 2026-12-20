var ground: [3072]i32 = @splat(0);
var exposed: [3072]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Computes directional terrain shadows and direct solar exposure from integer horizon envelopes.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var latitude: i32 = 0;
  while (latitude < 24) {
    var pos: i32 = 0;
    while (pos < 3072) {
      const x: i32 = @rem(pos, 64);
      const y: i32 = @divTrunc(pos, 64);
      ground[@intCast(pos)] = (45 + @rem((((@divTrunc(x, 5) * @divTrunc(y, 7)) * 19) + (latitude * 53)), 173)) + @rem((((x * 31) + (y * 13)) + (latitude * 37)), 57);
      exposed[@intCast(pos)] = 0;
      pos = pos + 1;
    }
    var direction: i32 = 0;
    while (direction < 4) {
      const slope: i32 = 3 + @rem(((direction * 13) + (latitude * 19)), 27);
      var lines: i32 = 48;
      var steps: i32 = 64;
      if (direction > 1) {
        lines = 64;
        steps = 48;
      }
      var line_id: i32 = 0;
      while (line_id < lines) {
        var step_id: i32 = 0;
        var skyline: i32 = 0;
        while (step_id < steps) {
          pos = (line_id * 64) + step_id;
          if (direction == 1) {
            pos = ((line_id * 64) + 63) - step_id;
          } else if (direction == 2) {
            pos = (64 * step_id) + line_id;
          } else if (direction == 3) {
            pos = (64 * (47 - step_id)) + line_id;
          }
          const projection: i32 = (ground[@intCast(pos)] * 16) + (slope * step_id);
          if (projection >= skyline) {
            exposed[@intCast(pos)] = (exposed[@intCast(pos)] + 20) + slope;
            skyline = projection;
          }
          step_id = step_id + 1;
        }
        line_id = line_id + 1;
      }
      direction = direction + 1;
    }
    pos = 0;
    while (pos < 3072) {
      digest = mix(digest, exposed[@intCast(pos)]);
      pos = pos + 1;
    }
    latitude = latitude + 1;
  }
  return digest;
}
