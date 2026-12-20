var pixels: [5120]i32 = @splat(0);
var costs: [5120]i32 = @splat(0);
var parents: [5120]i32 = @splat(0);
var seam: [64]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Removes six minimum-energy vertical seams from each of eight grayscale panoramas.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var frame: i32 = 0;
  while (frame < 8) {
    var y: i32 = 0;
    while (y < 64) {
      var x: i32 = 0;
      while (x < 80) {
        pixels[@intCast(((y * 80) + x))] = @rem((((((x * x) + (y * 31)) + ((x * y) * 3)) + ((@divTrunc(x, 11) * @divTrunc(y, 9)) * 17)) + (frame * (101 + x))), 256);
        x = x + 1;
      }
      y = y + 1;
    }
    var width: i32 = 80;
    while (width > 74) {
      y = 0;
      while (y < 64) {
        var x: i32 = 0;
        while (x < width) {
          const p: i32 = (y * 80) + x;
          var l: i32 = p;
          var r: i32 = p;
          var u: i32 = p;
          var d: i32 = p;
          if (x > 0) {
            l = p - 1;
          }
          if ((x + 1) < width) {
            r = p + 1;
          }
          if (y > 0) {
            u = p - 80;
          }
          if (y < 63) {
            d = p + 80;
          }
          const gx: i32 = pixels[@intCast(r)] - pixels[@intCast(l)];
          const gy: i32 = pixels[@intCast(d)] - pixels[@intCast(u)];
          var energy: i32 = (gx * gx) + (gy * gy);
          var parent: i32 = x;
          if (y > 0) {
            if (x > 0) {
              parent = x - 1;
            }
            if (costs[@intCast(u)] < costs[@intCast((((y * 80) - 80) + parent))]) {
              parent = x;
            }
            if ((x + 1) < width) {
              if (costs[@intCast((u + 1))] < costs[@intCast((((y * 80) - 80) + parent))]) {
                parent = x + 1;
              }
            }
            energy = energy + costs[@intCast((((y * 80) - 80) + parent))];
          }
          costs[@intCast(p)] = energy;
          parents[@intCast(p)] = parent;
          x = x + 1;
        }
        y = y + 1;
      }
      var best: i32 = 0;
      var candidate: i32 = 1;
      while (candidate < width) {
        if (costs[@intCast((5040 + candidate))] < costs[@intCast((5040 + best))]) {
          best = candidate;
        }
        candidate = candidate + 1;
      }
      digest = mix(digest, @rem(costs[@intCast((5040 + best))], 16777213));
      y = 64;
      while (y > 0) {
        y = y - 1;
        seam[@intCast(y)] = best;
        best = parents[@intCast(((y * 80) + best))];
      }
      y = 0;
      while (y < 64) {
        var x: i32 = seam[@intCast(y)];
        digest = mix(digest, x);
        while ((x + 1) < width) {
          pixels[@intCast(((y * 80) + x))] = pixels[@intCast((((y * 80) + x) + 1))];
          x = x + 1;
        }
        y = y + 1;
      }
      width = width - 1;
    }
    y = 0;
    while (y < 64) {
      var x: i32 = 0;
      while (x < width) {
        digest = mix(digest, pixels[@intCast(((y * 80) + x))]);
        x = x + 1;
      }
      y = y + 1;
    }
    frame = frame + 1;
  }
  return digest;
}
