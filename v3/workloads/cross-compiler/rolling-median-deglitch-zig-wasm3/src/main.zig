var window: [128]i32 = @splat(0);
var histogram: [256]i32 = @splat(0);
var buckets: [16]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Repairs short sensor impulses using two-level rolling histograms and median-centered deviation thresholds.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var channel: i32 = 0;
  while (channel < 28) {
    var value: i32 = 0;
    while (value < 256) {
      histogram[@intCast(value)] = 0;
      value = value + 1;
    }
    var group: i32 = 0;
    while (group < 16) {
      buckets[@intCast(group)] = 0;
      group = group + 1;
    }
    var sample: i32 = 0;
    var corrected: i32 = 0;
    while (sample < 4096) {
      const center: i32 = 80 + @rem(((@divTrunc(sample, 17) * 19) + (channel * 17)), 95);
      var reading: i32 = (center + @rem(((sample * 97) + (channel * 73)), 37)) - 18;
      if (@rem((((sample * 53) + (channel * 47)) + (@divTrunc(sample, 13) * 19)), 83) < 6) {
        reading = @rem(((sample * 97) + (channel * 19)), 256);
      }
      const cursor: i32 = @rem(sample, 128);
      var count: i32 = sample + 1;
      if (sample >= 128) {
        const dropped: i32 = window[@intCast(cursor)];
        histogram[@intCast(dropped)] = histogram[@intCast(dropped)] - 1;
        group = @divTrunc(dropped, 16);
        buckets[@intCast(group)] = buckets[@intCast(group)] - 1;
        count = 128;
      }
      window[@intCast(cursor)] = reading;
      histogram[@intCast(reading)] = histogram[@intCast(reading)] + 1;
      group = @divTrunc(reading, 16);
      buckets[@intCast(group)] = buckets[@intCast(group)] + 1;
      var rank: i32 = @divTrunc((count + 1), 2);
      group = 0;
      while (rank > buckets[@intCast(group)]) {
        rank = rank - buckets[@intCast(group)];
        group = group + 1;
      }
      var median: i32 = 16 * group;
      while (rank > histogram[@intCast(median)]) {
        rank = rank - histogram[@intCast(median)];
        median = median + 1;
      }
      var diff: i32 = reading - median;
      if (diff < 0) {
        diff = 0 - diff;
      }
      if (diff > (43 + @rem(channel, 11))) {
        corrected = corrected + 1;
        reading = median;
      }
      digest = mix(digest, reading);
      sample = sample + 1;
    }
    digest = mix(digest, corrected);
    channel = channel + 1;
  }
  return digest;
}
