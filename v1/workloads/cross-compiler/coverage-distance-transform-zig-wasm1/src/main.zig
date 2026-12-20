var base_map: [3072]i32 = @splat(0);
var horizontal: [3072]i32 = @splat(0);
var result_map: [3072]i32 = @splat(0);
var ridge: [64]i32 = @splat(0);
var boundary: [64]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Computes exact nearest-hub squared distances with separable one-dimensional lower envelopes.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var district: i32 = 0;
  while (district < 22) {
    var x: i32 = 0;
    while (x < 3072) {
      base_map[@intCast(x)] = 16384;
      if (@rem((((x * 97) + (@divTrunc(x, 29) * 43)) + (17 * district)), 199) < 4) {
        base_map[@intCast(x)] = 0;
      }
      x = x + 1;
    }
    var axis: i32 = 0;
    while (axis < 2) {
      var lines: i32 = 48;
      var span: i32 = 64;
      var stride: i32 = 1;
      if (axis == 1) {
        lines = 64;
        span = 48;
        stride = 64;
      }
      var line_id: i32 = 0;
      while (line_id < lines) {
        var origin: i32 = line_id * 64;
        if (axis == 1) {
          origin = line_id;
        }
        var size: i32 = 1;
        ridge[@intCast(0)] = 0;
        boundary[@intCast(0)] = (-16384);
        var pos: i32 = 1;
        while (pos < span) {
          const p: i32 = origin + (pos * stride);
          var current: i32 = base_map[@intCast(p)];
          if (axis == 1) {
            current = horizontal[@intCast(p)];
          }
          var start_at: i32 = 0;
          var searching: i32 = 1;
          while (searching > 0) {
            const prior: i32 = ridge[@intCast((size - 1))];
            const q: i32 = origin + (prior * stride);
            var previous: i32 = base_map[@intCast(q)];
            if (axis == 1) {
              previous = horizontal[@intCast(q)];
            }
            const numerator: i32 = ((current + (pos * pos)) - previous) - (prior * prior);
            const denominator: i32 = 2 * (pos - prior);
            start_at = @divTrunc(numerator, denominator);
            if ((numerator > 0 and @rem(numerator, denominator) > 0)) {
              start_at = start_at + 1;
            }
            if (start_at > boundary[@intCast((size - 1))]) {
              searching = 0;
            } else {
              size = size - 1;
            }
          }
          ridge[@intCast(size)] = pos;
          boundary[@intCast(size)] = start_at;
          size = size + 1;
          pos = pos + 1;
        }
        var v: i32 = 0;
        pos = 0;
        while (pos < span) {
          var next_id: i32 = v + 1;
          var choosing: i32 = 1;
          while ((next_id < size and choosing > 0)) {
            if (boundary[@intCast(next_id)] <= pos) {
              v = next_id;
              next_id = next_id + 1;
            } else {
              choosing = 0;
            }
          }
          const source_id: i32 = ridge[@intCast(v)];
          const delta: i32 = pos - source_id;
          const q: i32 = origin + (source_id * stride);
          const p: i32 = origin + (pos * stride);
          if (axis == 0) {
            horizontal[@intCast(p)] = base_map[@intCast(q)] + (delta * delta);
          } else {
            result_map[@intCast(p)] = horizontal[@intCast(q)] + (delta * delta);
          }
          pos = pos + 1;
        }
        line_id = line_id + 1;
      }
      axis = axis + 1;
    }
    x = 0;
    while (x < 3072) {
      digest = mix(digest, result_map[@intCast(x)]);
      x = x + 1;
    }
    district = district + 1;
  }
  return digest;
}
