var luminance: [20480]i32 = @splat(0);
var usable: [20480]i32 = @splat(0);
var tile_exposure: [80]i32 = @splat(0);
var tile_saturation: [80]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&tile_exposure, 0);
    @memset(&tile_saturation, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Accumulates optical exposure and saturation counts over masked tiles from a bank of inspection sensors.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var frame: i32 = 0;
  while (frame < 18) {
    resetWorkingSet();
    var i: i32 = 0;
    while (i < 20480) {
      const x: i32 = @rem(i, 160);
      const y: i32 = @divTrunc(i, 160);
      luminance[@intCast(i)] = @rem(((((x * 31) + (y * 19)) + ((x * y) * 13)) + ((@divTrunc(x, 17) * frame) * 47)), 1024);
      var mask_value: i32 = 1;
      if (@rem((((x * 11) + (y * 17)) + (frame * 31)), 73) < 7) {
        mask_value = 0;
      }
      usable[@intCast(i)] = mask_value;
      i = i + 1;
    }
    i = 0;
    i = 0;
    while (i < 20480) {
      const x: i32 = @rem(i, 160);
      const y: i32 = @divTrunc(i, 160);
      const tile: i32 = @divTrunc(x, 16) + (10 * @divTrunc(y, 16));
      const reading: i32 = luminance[@intCast(i)];
      tile_exposure[@intCast(tile)] = tile_exposure[@intCast(tile)] + (reading * usable[@intCast(i)]);
      if ((reading >= 984 and usable[@intCast(i)] > 0)) {
        tile_saturation[@intCast(tile)] = tile_saturation[@intCast(tile)] + 1;
      }
      i = i + 1;
    }
    i = 0;
    while (i < 80) {
      digest = mix(digest, tile_exposure[@intCast(i)]);
      digest = mix(digest, tile_saturation[@intCast(i)]);
      i = i + 1;
    }
    frame = frame + 1;
  }
  return digest;
}
