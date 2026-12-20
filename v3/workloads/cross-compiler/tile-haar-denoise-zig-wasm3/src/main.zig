var image: [4096]i32 = @splat(0);
var lifting: [64]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Performs three levels of reversible integer Haar lifting and hard-threshold denoising on tiled scanner images.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var tile: i32 = 0;
  while (tile < 28) {
    var pos: i32 = 0;
    while (pos < 4096) {
      const y: i32 = @divTrunc(pos, 64);
      const x: i32 = @rem(pos, 64);
      image[@intCast(pos)] = @rem(((((x * 13) + (y * 17)) + ((@divTrunc(x, 9) * @divTrunc(y, 13)) * 71)) + (tile * 19)), 257) + @rem((((x * y) * 31) + tile), 23);
      pos = pos + 1;
    }
    var span: i32 = 64;
    while (span > 8) {
      var axis: i32 = 0;
      while (axis < 2) {
        var scan: i32 = 0;
        while (scan < span) {
          var starting: i32 = scan * 64;
          var stride: i32 = 1;
          if (axis == 1) {
            starting = scan;
            stride = 64;
          }
          var pair: i32 = 0;
          const half: i32 = @divTrunc(span, 2);
          while (pair < half) {
            const p: i32 = starting + ((pair * 2) * stride);
            const a: i32 = image[@intCast(p)];
            const d: i32 = image[@intCast((p + stride))] - a;
            lifting[@intCast(pair)] = a + @divTrunc(d, 2);
            lifting[@intCast((pair + half))] = d;
            pair = pair + 1;
          }
          var pixel: i32 = 0;
          while (pixel < span) {
            image[@intCast((starting + (pixel * stride)))] = lifting[@intCast(pixel)];
            pixel = pixel + 1;
          }
          scan = scan + 1;
        }
        axis = axis + 1;
      }
      span = @divTrunc(span, 2);
    }
    pos = 0;
    while (pos < 4096) {
      if ((@divTrunc(pos, 64) >= 8 or @rem(pos, 64) >= 8)) {
        const detail: i32 = image[@intCast(pos)];
        if ((detail > (-13) and detail < 13)) {
          image[@intCast(pos)] = 0;
        }
      }
      pos = pos + 1;
    }
    span = 16;
    while (span <= 64) {
      var axis: i32 = 0;
      while (axis < 2) {
        var scan: i32 = 0;
        while (scan < span) {
          var starting: i32 = scan;
          var stride: i32 = 64;
          if (axis == 1) {
            starting = scan * 64;
            stride = 1;
          }
          var pair: i32 = 0;
          const half: i32 = @divTrunc(span, 2);
          while (pair < half) {
            const avg: i32 = image[@intCast((starting + (pair * stride)))];
            const d: i32 = image[@intCast((starting + ((pair + half) * stride)))];
            const a: i32 = avg - @divTrunc(d, 2);
            lifting[@intCast((2 * pair))] = a;
            lifting[@intCast(((2 * pair) + 1))] = a + d;
            pair = pair + 1;
          }
          var pixel: i32 = 0;
          while (pixel < span) {
            image[@intCast((starting + (pixel * stride)))] = lifting[@intCast(pixel)];
            pixel = pixel + 1;
          }
          scan = scan + 1;
        }
        axis = axis + 1;
      }
      span = span * 2;
    }
    pos = 0;
    while (pos < 4096) {
      digest = mix(digest, (image[@intCast(pos)] + 1024));
      pos = pos + 1;
    }
    tile = tile + 1;
  }
  return digest;
}
