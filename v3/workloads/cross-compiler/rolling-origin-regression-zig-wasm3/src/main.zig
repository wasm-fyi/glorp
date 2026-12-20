var past_input: [89]i32 = @splat(0);
var past_output: [89]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Fits rolling fixed-point sensor calibration lines, predicting each incoming sample before updating the window.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var channel: i32 = 0;
  while (channel < 32) {
    var n: i32 = 0;
    var slot: i32 = 0;
    var sx: i32 = 0;
    var sy: i32 = 0;
    var sxx: i32 = 0;
    var sxy: i32 = 0;
    var t: i32 = 0;
    while (t < 8192) {
      const input_value: i32 = @rem((((t * 37) + (channel * 13)) + (@divTrunc(t, 41) * 17)), 128);
      const response: i32 = (160 + (input_value * (4 + @rem((@divTrunc(t, 641) + channel), 5)))) + @rem(((t * 113) + (channel * 31)), 61);
      if (n > 4) {
        const variance: i32 = (n * sxx) - (sx * sx);
        const covariance: i32 = (n * sxy) - (sx * sy);
        var slope: i32 = 0;
        if (variance > 0) {
          slope = @divTrunc((4 * covariance), variance);
        }
        const center: i32 = @divTrunc(sy, n);
        const origin: i32 = @divTrunc(sx, n);
        const forecast: i32 = center + @divTrunc((slope * (input_value - origin)), 4);
        var deviation: i32 = response - forecast;
        if (deviation < 0) {
          deviation = 0 - deviation;
        }
        digest = mix(digest, (((deviation * 31) + (4 * forecast)) + 8192));
      }
      if (n == 89) {
        const old_x: i32 = past_input[@intCast(slot)];
        const old_y: i32 = past_output[@intCast(slot)];
        sx = sx - old_x;
        sy = sy - old_y;
        sxx = sxx - (old_x * old_x);
        sxy = sxy - (old_x * old_y);
      } else {
        n = n + 1;
      }
      past_input[@intCast(slot)] = input_value;
      past_output[@intCast(slot)] = response;
      sx = sx + input_value;
      sy = sy + response;
      sxx = sxx + (input_value * input_value);
      sxy = sxy + (input_value * response);
      slot = @rem((slot + 1), 89);
      t = t + 1;
    }
    channel = channel + 1;
  }
  return digest;
}
