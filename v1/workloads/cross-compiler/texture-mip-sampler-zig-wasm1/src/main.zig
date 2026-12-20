var texels: [4096]i32 = @splat(0);
var mip_one: [1024]i32 = @splat(0);
var mip_two: [256]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Builds two image mip levels and evaluates subpixel bilinear samples along deterministic camera paths.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var mip_case: i32 = 0;
  while (mip_case < 28) {
    var pos: i32 = 0;
    while (pos < 4096) {
      const x: i32 = @rem(pos, 64);
      const y: i32 = @divTrunc(pos, 64);
      texels[@intCast(pos)] = @rem(((((x * 73) + (y * 43)) + (mip_case * 29)) + ((@divTrunc(x, 9) * @divTrunc(y, 5)) * 67)), 256);
      pos = pos + 1;
    }
    pos = 0;
    while (pos < 1024) {
      const base: i32 = (@divTrunc(pos, 32) * 128) + (@rem(pos, 32) * 2);
      mip_one[@intCast(pos)] = @divTrunc(((((texels[@intCast(base)] + texels[@intCast((base + 1))]) + texels[@intCast((base + 64))]) + texels[@intCast((base + 65))]) + 2), 4);
      pos = pos + 1;
    }
    pos = 0;
    while (pos < 256) {
      const base: i32 = (@divTrunc(pos, 16) * 64) + (@rem(pos, 16) * 2);
      mip_two[@intCast(pos)] = @divTrunc(((((mip_one[@intCast(base)] + mip_one[@intCast((base + 1))]) + mip_one[@intCast((base + 32))]) + mip_one[@intCast((base + 33))]) + 2), 4);
      pos = pos + 1;
    }
    var sample: i32 = 0;
    while (sample < 8192) {
      var x_fp: i32 = @rem((((sample * (97 + @rem(mip_case, 11))) + (@divTrunc(sample, 37) * 71)) + (mip_case * 19)), 4096);
      var y_fp: i32 = @rem((((sample * (59 + @rem(mip_case, 17))) + (@divTrunc(sample, 23) * 131)) + (mip_case * 37)), 4096);
      const level: i32 = @rem((((sample * 13) + (mip_case * 7)) + (@divTrunc(sample, 89) * 31)), 3);
      var band: i32 = 64;
      if (level == 1) {
        band = 32;
      } else if (level == 2) {
        band = 16;
      }
      const scale: i32 = @divTrunc(64, band);
      x_fp = @divTrunc(x_fp, scale);
      y_fp = @divTrunc(y_fp, scale);
      const x: i32 = @divTrunc(x_fp, 64);
      const y: i32 = @divTrunc(y_fp, 64);
      const xf: i32 = @rem(x_fp, 64);
      const yf: i32 = @rem(y_fp, 64);
      const r: i32 = @rem((x + 1), band);
      const b: i32 = @rem((y + 1), band);
      var a00: i32 = 0;
      var a01: i32 = 0;
      var a10: i32 = 0;
      var a11: i32 = 0;
      if (level == 0) {
        a00 = texels[@intCast(((y * band) + x))];
        a01 = texels[@intCast(((y * band) + r))];
        a10 = texels[@intCast(((b * band) + x))];
        a11 = texels[@intCast(((b * band) + r))];
      } else if (level == 1) {
        a00 = mip_one[@intCast(((y * band) + x))];
        a01 = mip_one[@intCast(((y * band) + r))];
        a10 = mip_one[@intCast(((b * band) + x))];
        a11 = mip_one[@intCast(((b * band) + r))];
      } else {
        a00 = mip_two[@intCast(((y * band) + x))];
        a01 = mip_two[@intCast(((y * band) + r))];
        a10 = mip_two[@intCast(((b * band) + x))];
        a11 = mip_two[@intCast(((b * band) + r))];
      }
      const top: i32 = (a00 * (64 - xf)) + (a01 * xf);
      const bottom: i32 = (a10 * (64 - xf)) + (a11 * xf);
      const value: i32 = @divTrunc((((top * (64 - yf)) + (bottom * yf)) + 2048), 4096);
      digest = mix(digest, value);
      sample = sample + 1;
    }
    mip_case = mip_case + 1;
  }
  return digest;
}
