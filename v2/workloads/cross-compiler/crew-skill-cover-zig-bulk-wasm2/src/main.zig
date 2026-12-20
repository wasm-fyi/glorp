var optimal: [512]i32 = @splat(0);
var next_cost: [512]i32 = @splat(0);
var merged_map: [512]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Finds minimum-cost maintenance crews for required skill masks using snapshot dynamic programming.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var project: i32 = 0;
  while (project < 48) {
    var subset: i32 = 0;
    while (subset < 512) {
      optimal[@intCast(subset)] = 20000;
      subset = subset + 1;
    }
    optimal[@intCast(0)] = 0;
    var worker: i32 = 0;
    while (worker < 57) {
      const skills: i32 = @rem((((worker * 53) + (project * 31)) + (@divTrunc(worker, 11) * 173)), 512);
      const charge: i32 = 31 + @rem((((worker * 71) + (project * 13)) + (@divTrunc(worker, 5) * 19)), 877);
      @memcpy(@as([*]u8, @ptrCast(&next_cost))[0..@as(usize, @intCast(512 * 4))], @as([*]u8, @ptrCast(&optimal))[0..@as(usize, @intCast(512 * 4))]);
      subset = 512;
      merged_map[@intCast(0)] = skills;
      var stride: i32 = 1;
      while (stride < 512) {
        var added: i32 = 0;
        if (@rem(@divTrunc(skills, stride), 2) == 0) {
          added = stride;
        }
        subset = 0;
        while (subset < stride) {
          merged_map[@intCast((subset + stride))] = merged_map[@intCast(subset)] + added;
          subset = subset + 1;
        }
        stride = stride * 2;
      }
      subset = 0;
      while (subset < 512) {
        const merged: i32 = merged_map[@intCast(subset)];
        const quote: i32 = optimal[@intCast(subset)] + charge;
        if (quote < next_cost[@intCast(merged)]) {
          next_cost[@intCast(merged)] = quote;
        }
        subset = subset + 1;
      }
      @memcpy(@as([*]u8, @ptrCast(&optimal))[0..@as(usize, @intCast(512 * 4))], @as([*]u8, @ptrCast(&next_cost))[0..@as(usize, @intCast(512 * 4))]);
      subset = 512;
      worker = worker + 1;
    }
    var bit: i32 = 1;
    while (bit < 512) {
      subset = 0;
      while (subset < 512) {
        if (@rem(@divTrunc(subset, bit), 2) == 0) {
          const bigger: i32 = subset + bit;
          if (optimal[@intCast(bigger)] < optimal[@intCast(subset)]) {
            optimal[@intCast(subset)] = optimal[@intCast(bigger)];
          }
        }
        subset = subset + 1;
      }
      bit = bit * 2;
    }
    subset = 0;
    while (subset < 512) {
      digest = mix(digest, optimal[@intCast(subset)]);
      subset = subset + 1;
    }
    project = project + 1;
  }
  return digest;
}
