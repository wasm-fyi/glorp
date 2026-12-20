var readings: [1536]i32 = @splat(0);
var residuals: [1536]i32 = @splat(0);
var packet: [32768]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Compresses bounded sensor residuals with block-adaptive Rice coding and verifies decoded samples.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var record_id: i32 = 0;
  while (record_id < 24) {
    var offset: i32 = 0;
    var previous: i32 = 1024;
    var i: i32 = 0;
    while (i < 1536) {
      var sample: i32 = (960 + (@divTrunc(i, 48) * 7)) + (@rem(i, 48) * (1 + @rem((record_id + @divTrunc(i, 193)), 5)));
      sample = sample + @rem(((i * 11) + (record_id * 31)), (3 + @rem(@divTrunc(i, 128), 17)));
      const delta: i32 = sample - previous;
      var code: i32 = 2 * delta;
      if (delta < 0) {
        code = (0 - (2 * delta)) - 1;
      }
      readings[@intCast(i)] = sample;
      residuals[@intCast(i)] = code;
      previous = sample;
      i = i + 1;
    }
    var base: i32 = 0;
    while (base < 1536) {
      var sum: i32 = 0;
      i = base;
      while (i < (base + 48)) {
        sum = sum + residuals[@intCast(i)];
        i = i + 1;
      }
      var divisor: i32 = 1;
      while ((divisor * 96) < sum) {
        divisor = divisor * 2;
      }
      packet[@intCast(offset)] = divisor;
      offset = offset + 1;
      i = base;
      while (i < (base + 48)) {
        const code: i32 = residuals[@intCast(i)];
        var prefix: i32 = @divTrunc(code, divisor);
        while (prefix > 0) {
          packet[@intCast(offset)] = 0;
          offset = offset + 1;
          prefix = prefix - 1;
        }
        packet[@intCast(offset)] = 1;
        offset = offset + 1;
        const remain: i32 = @rem(code, divisor);
        var weight: i32 = 1;
        while (weight < divisor) {
          packet[@intCast(offset)] = @rem(@divTrunc(remain, weight), 2);
          offset = offset + 1;
          weight = weight * 2;
        }
        i = i + 1;
      }
      base = base + 48;
    }
    digest = mix(digest, offset);
    previous = 1024;
    offset = 0;
    base = 0;
    while (base < 1536) {
      const divisor: i32 = packet[@intCast(offset)];
      offset = offset + 1;
      i = base;
      while (i < (base + 48)) {
        var code: i32 = 0;
        while (packet[@intCast(offset)] == 0) {
          code = code + divisor;
          offset = offset + 1;
        }
        offset = offset + 1;
        var weight: i32 = 1;
        while (weight < divisor) {
          code = code + (weight * packet[@intCast(offset)]);
          offset = offset + 1;
          weight = weight * 2;
        }
        var delta: i32 = @divTrunc(code, 2);
        if (@rem(code, 2) > 0) {
          delta = (0 - delta) - 1;
        }
        previous = previous + delta;
        digest = mix(digest, (previous + readings[@intCast(i)]));
        i = i + 1;
      }
      base = base + 48;
    }
    record_id = record_id + 1;
  }
  return digest;
}
