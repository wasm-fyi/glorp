var first_frame: [3072]i32 = @splat(0);
var second_frame: [3072]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Searches displaced block candidates with a sum-of-absolute-differences cost and motion tie-breaking.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var pair_id: i32 = 0;
  while (pair_id < 18) {
    var sample: i32 = 0;
    while (sample < 3072) {
      const y: i32 = @divTrunc(sample, 64);
      const x: i32 = @rem(sample, 64);
      first_frame[@intCast(sample)] = @rem(((((x * 97) + (y * 131)) + ((@divTrunc(x, 9) * @divTrunc(y, 7)) * 43)) + (pair_id * 19)), 256);
      sample = sample + 1;
    }
    sample = 0;
    while (sample < 3072) {
      const y: i32 = @divTrunc(sample, 64);
      const x: i32 = @rem(sample, 64);
      const sx: i32 = @rem(((((x + 64) + (@divTrunc(x, 21) * 2)) - @rem(pair_id, 5)) - 1), 64);
      const sy: i32 = @rem(((((y + 48) + (@divTrunc(y, 17) * 3)) - @rem(pair_id, 7)) - 1), 48);
      second_frame[@intCast(sample)] = @rem((first_frame[@intCast(((sy * 64) + sx))] + @rem(((sample * 17) + (pair_id * 19)), 7)), 256);
      sample = sample + 1;
    }
    var y: i32 = 4;
    while (y < 36) {
      var x: i32 = 4;
      while (x < 52) {
        var vertical: i32 = 0;
        var winner: i32 = 100000;
        var mv: i32 = 0;
        while (vertical < 9) {
          var horizontal: i32 = 0;
          while (horizontal < 9) {
            const fx: i32 = (x + horizontal) - 4;
            const fy: i32 = (y + vertical) - 4;
            var error_value: i32 = 0;
            var j: i32 = 0;
            while (j < 8) {
              var i: i32 = 0;
              while (i < 8) {
                var diff: i32 = first_frame[@intCast(((((fy + j) * 64) + fx) + i))] - second_frame[@intCast(((((y + j) * 64) + x) + i))];
                if (diff < 0) {
                  diff = 0 - diff;
                }
                error_value = error_value + diff;
                i = i + 1;
              }
              j = j + 1;
            }
            const dx: i32 = horizontal - 4;
            const dy: i32 = vertical - 4;
            error_value = ((error_value * 17) + (dx * dx)) + (dy * dy);
            if (error_value < winner) {
              winner = error_value;
              mv = (9 * vertical) + horizontal;
            }
            horizontal = horizontal + 1;
          }
          vertical = vertical + 1;
        }
        digest = mix(digest, mv);
        digest = mix(digest, winner);
        x = x + 8;
      }
      y = y + 8;
    }
    pair_id = pair_id + 1;
  }
  return digest;
}
