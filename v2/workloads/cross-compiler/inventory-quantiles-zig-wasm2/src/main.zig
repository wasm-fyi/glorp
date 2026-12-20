var bin_counts: [1025]i32 = @splat(0);
var inventory: [3072]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&bin_counts, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Uses a Fenwick histogram to track stock price percentiles during alternating batched restocks and markdowns.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var region: i32 = 0;
  while (region < 14) {
    resetWorkingSet();
    var pos: i32 = 1025;
    var item: i32 = 0;
    while (item < 3072) {
      const price: i32 = 1 + @rem((((item * 23) + (@divTrunc(item, 11) * 69)) + (region * 7)), 1024);
      inventory[@intCast(item)] = price;
      pos = price;
      while (pos <= 1024) {
        bin_counts[@intCast(pos)] = bin_counts[@intCast(pos)] + 1;
        var step: i32 = 1;
        while (@rem(@divTrunc(pos, step), 2) == 0) {
          step = step * 2;
        }
        pos = pos + step;
      }
      item = item + 1;
    }
    var order: i32 = 0;
    while (order < 3072) {
      item = @rem(((order * 19) + (region * 7)), 3072);
      const old_price: i32 = inventory[@intCast(item)];
      const new_price: i32 = 1 + @rem((((old_price * 5) + (@rem(order, 17) * 39)) + region), 1024);
      inventory[@intCast(item)] = new_price;
      pos = old_price;
      while (pos <= 1024) {
        bin_counts[@intCast(pos)] = bin_counts[@intCast(pos)] - 1;
        var step: i32 = 1;
        while (@rem(@divTrunc(pos, step), 2) == 0) {
          step = step * 2;
        }
        pos = pos + step;
      }
      pos = new_price;
      while (pos <= 1024) {
        bin_counts[@intCast(pos)] = bin_counts[@intCast(pos)] + 1;
        var step: i32 = 1;
        while (@rem(@divTrunc(pos, step), 2) == 0) {
          step = step * 2;
        }
        pos = pos + step;
      }
      if (@rem(order, 13) == 0) {
        var target: i32 = 1 + @rem(((order * 179) + (region * 7)), 3072);
        var jump: i32 = 1024;
        pos = 0;
        while (jump > 0) {
          const candidate: i32 = pos + jump;
          if (candidate <= 1024) {
            if (bin_counts[@intCast(candidate)] < target) {
              target = target - bin_counts[@intCast(candidate)];
              pos = candidate;
            }
          }
          jump = @divTrunc(jump, 2);
        }
        digest = mix(digest, (pos + 1));
      }
      order = order + 1;
    }
    region = region + 1;
  }
  return digest;
}
