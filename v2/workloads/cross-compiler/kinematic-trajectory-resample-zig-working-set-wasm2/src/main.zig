var timestamps: [192]i32 = @splat(0);
var positions: [192]i32 = @splat(0);
var tangent: [192]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Resamples irregular encoder readings using monotone cubic interpolation and tracks acceleration changes.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var shaft: i32 = 0;
  while (shaft < 36) {
    var tick: i32 = 0;
    var value: i32 = 2048;
    @memset(@as([*]u8, @ptrCast(&tangent))[0..@as(usize, @intCast(192 * 4))], 0);
    var point: i32 = 0;
    while (point < 192) {
      tick = (tick + 4) + @rem((((point * 41) + (shaft * 29)) + (@divTrunc(point, 17) * 11)), 17);
      const speed: i32 = @rem((((point * 17) + (shaft * 31)) + (@divTrunc(point, 23) * 7)), 71) - 30;
      value = value + speed;
      timestamps[@intCast(point)] = tick;
      positions[@intCast(point)] = value;
      point = point + 1;
    }
    point = 1;
    while (point < 191) {
      const left: i32 = positions[@intCast(point)] - positions[@intCast((point - 1))];
      const right: i32 = positions[@intCast((point + 1))] - positions[@intCast(point)];
      if ((left * right) > 0) {
        const dtl: i32 = timestamps[@intCast(point)] - timestamps[@intCast((point - 1))];
        const dtr: i32 = timestamps[@intCast((point + 1))] - timestamps[@intCast(point)];
        tangent[@intCast(point)] = @divTrunc(((left + right) * 64), (dtl + dtr));
        var low: i32 = @divTrunc((left * 64), dtl);
        var high: i32 = @divTrunc((right * 64), dtr);
        if (low < 0) {
          low = 0 - low;
        }
        if (high < 0) {
          high = 0 - high;
        }
        if (high < low) {
          low = high;
        }
        if (tangent[@intCast(point)] > (2 * low)) {
          tangent[@intCast(point)] = 2 * low;
        }
        if (tangent[@intCast(point)] < (0 - (2 * low))) {
          tangent[@intCast(point)] = 0 - (2 * low);
        }
      }
      point = point + 1;
    }
    var span: i32 = 0;
    var filtered: i32 = positions[@intCast(0)];
    var previous: i32 = positions[@intCast(0)];
    var last_slope: i32 = 0;
    tick = timestamps[@intCast(0)];
    while (tick < timestamps[@intCast(191)]) {
      while (timestamps[@intCast((span + 1))] <= tick) {
        span = span + 1;
      }
      const interval: i32 = timestamps[@intCast((span + 1))] - timestamps[@intCast(span)];
      const offset: i32 = @divTrunc(((tick - timestamps[@intCast(span)]) * 64), interval);
      const t2: i32 = @divTrunc((offset * offset), 64);
      const t3: i32 = @divTrunc((t2 * offset), 64);
      const a: i32 = ((2 * t3) - (3 * t2)) + 64;
      const b: i32 = (t3 - (2 * t2)) + offset;
      const c: i32 = (3 * t2) - (2 * t3);
      const d: i32 = t3 - t2;
      const left_slope: i32 = @divTrunc((tangent[@intCast(span)] * interval), 64);
      const right_slope: i32 = @divTrunc((tangent[@intCast((span + 1))] * interval), 64);
      value = @divTrunc(((((a * positions[@intCast(span)]) + (b * left_slope)) + (c * positions[@intCast((span + 1))])) + (d * right_slope)), 64);
      filtered = @divTrunc(((3 * filtered) + value), 4);
      const slope: i32 = filtered - previous;
      const acceleration: i32 = slope - last_slope;
      digest = mix(digest, ((8192 + (filtered * 2)) + acceleration));
      previous = filtered;
      last_slope = slope;
      tick = tick + 3;
    }
    shaft = shaft + 1;
  }
  return digest;
}
