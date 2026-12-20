var summed: [6305]i32 = @splat(0);
var squared: [6305]i32 = @splat(0);
var sampled: [6144]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Binarizes unevenly illuminated document scans using integral sums, local variances and row run lengths.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var scan_id: i32 = 0;
  while (scan_id < 32) {
    var x: i32 = 0;
    while (x < 97) {
      summed[@intCast(x)] = 0;
      squared[@intCast(x)] = 0;
      x = x + 1;
    }
    var y: i32 = 0;
    while (y < 64) {
      var row_sum: i32 = 0;
      var row_square: i32 = 0;
      summed[@intCast(((y + 1) * 97))] = 0;
      squared[@intCast(((y + 1) * 97))] = 0;
      x = 0;
      while (x < 96) {
        var pixel: i32 = 126 + @rem((((x * 13) + (19 * @divTrunc(y, 11))) + (7 * scan_id)), 113);
        if (@rem(((x + (y * 7)) + (@divTrunc(scan_id, 2) * 13)), 31) < 8) {
          pixel = @divTrunc(pixel, 3) + @rem((x * y), 19);
        }
        sampled[@intCast(((y * 96) + x))] = pixel;
        row_sum = row_sum + pixel;
        row_square = row_square + (pixel * pixel);
        summed[@intCast(((((y + 1) * 97) + x) + 1))] = row_sum + summed[@intCast((((y * 97) + x) + 1))];
        squared[@intCast(((((y + 1) * 97) + x) + 1))] = row_square + squared[@intCast((((y * 97) + x) + 1))];
        x = x + 1;
      }
      y = y + 1;
    }
    y = 0;
    while (y < 64) {
      x = 0;
      var run: i32 = 0;
      while (x < 96) {
        var left: i32 = 0;
        var right: i32 = 96;
        var top: i32 = 0;
        var bottom: i32 = 64;
        if (x >= 5) {
          left = x - 5;
        }
        if (x < 90) {
          right = x + 6;
        }
        if (y >= 4) {
          top = y - 4;
        }
        if (y < 59) {
          bottom = y + 5;
        }
        const area: i32 = (right - left) * (bottom - top);
        const ul: i32 = (top * 97) + left;
        const ur: i32 = (top * 97) + right;
        const ll: i32 = (bottom * 97) + left;
        const lr: i32 = (bottom * 97) + right;
        const local_sum: i32 = ((summed[@intCast(lr)] + summed[@intCast(ul)]) - summed[@intCast(ur)]) - summed[@intCast(ll)];
        const local_square: i32 = ((squared[@intCast(lr)] + squared[@intCast(ul)]) - squared[@intCast(ur)]) - squared[@intCast(ll)];
        const avg: i32 = @divTrunc(local_sum, area);
        const spread: i32 = @divTrunc(local_square, area) - (avg * avg);
        var cut: i32 = avg - 9;
        if (spread > 2600) {
          cut = avg - 18;
        }
        if (sampled[@intCast(((y * 96) + x))] < cut) {
          run = run + 1;
        } else if (run > 0) {
          digest = mix(digest, (((x - run) * 128) + run));
          run = 0;
        }
        x = x + 1;
      }
      if (run > 0) {
        digest = mix(digest, (((96 - run) * 128) + run));
      }
      digest = mix(digest, (16384 + y));
      y = y + 1;
    }
    scan_id = scan_id + 1;
  }
  return digest;
}
