var pixels: [12288]i32 = @splat(0);
var gradient: [12288]i32 = @splat(0);
var orientation: [12288]i32 = @splat(0);
var histogram: [192]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&histogram, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Sobel gradients, non-maximum suppression and orientation histograms.
fn absolute(x: i32) i32 {
  if (x < 0) {
    return (-x);
  }
  return x;
}
export fn benchmark() i32 {
  var digest: i32 = 17;
  var frame: i32 = 0;
  while (frame < 14) {
    var i: i32 = 0;
    while (i < 12288) {
      const x: i32 = @rem(i, 128);
      const y: i32 = @divTrunc(i, 128);
      pixels[@intCast(i)] = @rem(((((x * x) + (y * 9)) + (frame * 21)) + ((@divTrunc(x, 23) * @divTrunc(y, 14)) * 71)), 256);
      gradient[@intCast(i)] = 0;
      i = i + 1;
    }
    resetWorkingSet();
    i = 192;
    var y: i32 = 1;
    while (y < 95) {
      var x: i32 = 1;
      while (x < 127) {
        const p: i32 = (y * 128) + x;
        const a: i32 = pixels[@intCast((p - 129))];
        const b: i32 = pixels[@intCast((p - 128))];
        const c: i32 = pixels[@intCast((p - 127))];
        const d: i32 = pixels[@intCast((p - 1))];
        const f: i32 = pixels[@intCast((p + 1))];
        const g: i32 = pixels[@intCast((p + 127))];
        const h: i32 = pixels[@intCast((p + 128))];
        const j: i32 = pixels[@intCast((p + 129))];
        const gx: i32 = ((((c + (2 * f)) + j) - a) - (2 * d)) - g;
        const gy: i32 = ((((g + (2 * h)) + j) - a) - (2 * b)) - c;
        const ax: i32 = absolute(gx);
        const ay: i32 = absolute(gy);
        var dir: i32 = 0;
        if ((ay * 2) < ax) {
          dir = 0;
        } else if ((ax * 2) < ay) {
          dir = 1;
        } else if ((gx * gy) >= 0) {
          dir = 2;
        } else {
          dir = 3;
        }
        orientation[@intCast(p)] = dir;
        gradient[@intCast(p)] = ax + ay;
        x = x + 1;
      }
      y = y + 1;
    }
    y = 1;
    while (y < 95) {
      var x: i32 = 1;
      while (x < 127) {
        const p: i32 = (y * 128) + x;
        const dir: i32 = orientation[@intCast(p)];
        var offset: i32 = 1;
        if (dir == 1) {
          offset = 128;
        } else if (dir == 2) {
          offset = 129;
        } else if (dir == 3) {
          offset = 127;
        }
        const weight: i32 = gradient[@intCast(p)];
        if ((weight > gradient[@intCast((p - offset))] and weight >= gradient[@intCast((p + offset))])) {
          const bin: i32 = (((@divTrunc(y, 16) * 8) + @divTrunc(x, 16)) * 4) + dir;
          histogram[@intCast(bin)] = histogram[@intCast(bin)] + weight;
        }
        x = x + 1;
      }
      y = y + 1;
    }
    i = 0;
    while (i < 192) {
      digest = mix(digest, histogram[@intCast(i)]);
      i = i + 1;
    }
    frame = frame + 1;
  }
  return digest;
}
