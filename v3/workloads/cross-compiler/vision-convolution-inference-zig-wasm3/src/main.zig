var pixels: [1728]i32 = @splat(0);
var weights: [162]i32 = @splat(0);
var features: [2904]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Runs a quantized vision layer with grouped convolution, bias, activation and spatial max pooling.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var image_id: i32 = 0;
  while (image_id < 24) {
    var pos: i32 = 0;
    while (pos < 1728) {
      const channel: i32 = @rem(pos, 3);
      const x: i32 = @rem(@divTrunc(pos, 3), 24);
      const y: i32 = @divTrunc(pos, 72);
      pixels[@intCast(pos)] = @rem((((((x * 71) + (y * 43)) + ((@divTrunc(x, 7) * @divTrunc(y, 5)) * 11)) + (image_id * 37)) + (channel * 53)), 127) - 63;
      pos = pos + 1;
    }
    pos = 0;
    while (pos < 162) {
      weights[@intCast(pos)] = @rem((((pos * 19) + (image_id * 3)) + (@divTrunc(pos, 17) * 7)), 17) - 8;
      pos = pos + 1;
    }
    var y: i32 = 0;
    while (y < 22) {
      var x: i32 = 0;
      while (x < 22) {
        var output_channel: i32 = 0;
        while (output_channel < 6) {
          var sum: i32 = @rem(((output_channel * 71) + (image_id * 31)), 256) - 128;
          var channel: i32 = 0;
          while (channel < 3) {
            if (@rem(channel, 2) == @rem(output_channel, 2)) {
              var index: i32 = 0;
              while (index < 9) {
                const source_pos: i32 = (((y + @divTrunc(index, 3)) * 72) + ((x + @rem(index, 3)) * 3)) + channel;
                const filter_pos: i32 = ((output_channel * 27) + (channel * 9)) + index;
                sum = sum + (pixels[@intCast(source_pos)] * weights[@intCast(filter_pos)]);
                index = index + 1;
              }
            }
            channel = channel + 1;
          }
          sum = @divTrunc(sum, 16);
          if (sum < 0) {
            sum = 0;
          }
          if (sum > 255) {
            sum = 255;
          }
          features[@intCast(((((y * 22) + x) * 6) + output_channel))] = sum;
          output_channel = output_channel + 1;
        }
        x = x + 1;
      }
      y = y + 1;
    }
    y = 0;
    while (y < 22) {
      var x: i32 = 0;
      while (x < 22) {
        var channel: i32 = 0;
        while (channel < 6) {
          const p: i32 = (((y * 22) + x) * 6) + channel;
          var value: i32 = features[@intCast(p)];
          if (features[@intCast((p + 6))] > value) {
            value = features[@intCast((p + 6))];
          }
          if (features[@intCast((p + 132))] > value) {
            value = features[@intCast((p + 132))];
          }
          if (features[@intCast((p + 138))] > value) {
            value = features[@intCast((p + 138))];
          }
          digest = mix(digest, value);
          channel = channel + 1;
        }
        x = x + 2;
      }
      y = y + 2;
    }
    image_id = image_id + 1;
  }
  return digest;
}
