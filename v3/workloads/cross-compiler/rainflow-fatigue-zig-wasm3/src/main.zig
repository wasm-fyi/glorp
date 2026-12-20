var extrema: [3072]i32 = @splat(0);
var cycle_histogram: [144]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Extracts reversals from noisy strain gauge traces and applies four-point rainflow fatigue counting.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var sensor: i32 = 0;
  while (sensor < 32) {
    var bucket: i32 = 0;
    while (bucket < 144) {
      cycle_histogram[@intCast(bucket)] = 0;
      bucket = bucket + 1;
    }
    var count: i32 = 0;
    var direction: i32 = 0;
    var prev: i32 = 0;
    var sample: i32 = 0;
    while (sample < 3072) {
      var phase: i32 = @rem((sample * (3 + @rem(sensor, 5))), 190);
      if (phase > 95) {
        phase = 190 - phase;
      }
      const reading: i32 = (768 + (phase * (5 + @rem(@divTrunc(sample, 317), 5)))) + @rem(((sample * 19) + (sensor * 71)), 143);
      var following: i32 = 0;
      if (reading > prev) {
        following = 1;
      } else if (reading < prev) {
        following = 2;
      }
      var reversal: i32 = 0;
      if (sample == 0) {
        reversal = 1;
        following = 0;
        prev = reading;
      } else if ((direction != 0 and following != 0 and direction != following)) {
        reversal = 1;
      }
      if (reversal > 0) {
        extrema[@intCast(count)] = prev;
        count = count + 1;
        var more: i32 = 1;
        while ((count >= 4 and more > 0)) {
          var left: i32 = extrema[@intCast((count - 3))] - extrema[@intCast((count - 4))];
          var middle: i32 = extrema[@intCast((count - 2))] - extrema[@intCast((count - 3))];
          var right: i32 = extrema[@intCast((count - 1))] - extrema[@intCast((count - 2))];
          if (left < 0) {
            left = 0 - left;
          }
          if (middle < 0) {
            middle = 0 - middle;
          }
          if (right < 0) {
            right = 0 - right;
          }
          if ((middle <= left and middle <= right)) {
            bucket = @divTrunc(middle, 8);
            cycle_histogram[@intCast(bucket)] = cycle_histogram[@intCast(bucket)] + 2;
            extrema[@intCast((count - 3))] = extrema[@intCast((count - 1))];
            count = count - 2;
          } else {
            more = 0;
          }
        }
      }
      if (following > 0) {
        direction = following;
      }
      prev = reading;
      sample = sample + 1;
    }
    if (prev != extrema[@intCast((count - 1))]) {
      extrema[@intCast(count)] = prev;
      count = count + 1;
    }
    var i: i32 = 1;
    while (i < count) {
      var partial: i32 = extrema[@intCast(i)] - extrema[@intCast((i - 1))];
      if (partial < 0) {
        partial = 0 - partial;
      }
      bucket = @divTrunc(partial, 8);
      cycle_histogram[@intCast(bucket)] = cycle_histogram[@intCast(bucket)] + 1;
      i = i + 1;
    }
    bucket = 0;
    while (bucket < 144) {
      digest = mix(digest, cycle_histogram[@intCast(bucket)]);
      bucket = bucket + 1;
    }
    sensor = sensor + 1;
  }
  return digest;
}
