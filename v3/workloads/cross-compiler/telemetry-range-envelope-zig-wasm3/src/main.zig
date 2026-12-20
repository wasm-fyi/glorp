var floor_tree: [4096]i32 = @splat(0);
var ceil_tree: [4096]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Maintains segment-tree minima and maxima for streaming sensor corrections and interval alarm queries.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var station: i32 = 0;
  while (station < 28) {
    var pos: i32 = 0;
    while (pos < 2048) {
      const value: i32 = @rem((((pos * 113) + (@divTrunc(pos, 31) * 73)) + (station * 19)), 2048);
      floor_tree[@intCast((pos + 2048))] = value;
      ceil_tree[@intCast((pos + 2048))] = value;
      pos = pos + 1;
    }
    pos = 2047;
    while (pos > 0) {
      var lo: i32 = floor_tree[@intCast((2 * pos))];
      var hi: i32 = ceil_tree[@intCast((2 * pos))];
      if (floor_tree[@intCast(((2 * pos) + 1))] < lo) {
        lo = floor_tree[@intCast(((2 * pos) + 1))];
      }
      if (ceil_tree[@intCast(((2 * pos) + 1))] > hi) {
        hi = ceil_tree[@intCast(((2 * pos) + 1))];
      }
      floor_tree[@intCast(pos)] = lo;
      ceil_tree[@intCast(pos)] = hi;
      pos = pos - 1;
    }
    var operation: i32 = 0;
    while (operation < 4096) {
      if (@rem(operation, 3) == 0) {
        pos = 2048 + @rem(((operation * 73) + (station * 19)), 2048);
        const value: i32 = @rem((((operation * 29) + (station * 131)) + (@divTrunc(operation, 13) * 337)), 2048);
        floor_tree[@intCast(pos)] = value;
        ceil_tree[@intCast(pos)] = value;
        pos = @divTrunc(pos, 2);
        while (pos > 0) {
          var lo: i32 = floor_tree[@intCast((2 * pos))];
          var hi: i32 = ceil_tree[@intCast((2 * pos))];
          if (floor_tree[@intCast(((2 * pos) + 1))] < lo) {
            lo = floor_tree[@intCast(((2 * pos) + 1))];
          }
          if (ceil_tree[@intCast(((2 * pos) + 1))] > hi) {
            hi = ceil_tree[@intCast(((2 * pos) + 1))];
          }
          floor_tree[@intCast(pos)] = lo;
          ceil_tree[@intCast(pos)] = hi;
          pos = @divTrunc(pos, 2);
        }
      } else {
        var left: i32 = @rem((((operation * 79) + (station * 89)) + (@divTrunc(operation, 17) * 189)), 1976);
        var right: i32 = (left + 2) + @rem(((operation * 13) + (station * 17)), 71);
        left = left + 2048;
        right = right + 2048;
        var low: i32 = 2048;
        var high: i32 = 0;
        while (left < right) {
          if (@rem(left, 2) == 1) {
            if (floor_tree[@intCast(left)] < low) {
              low = floor_tree[@intCast(left)];
            }
            if (ceil_tree[@intCast(left)] > high) {
              high = ceil_tree[@intCast(left)];
            }
            left = left + 1;
          }
          if (@rem(right, 2) == 1) {
            right = right - 1;
            if (floor_tree[@intCast(right)] < low) {
              low = floor_tree[@intCast(right)];
            }
            if (ceil_tree[@intCast(right)] > high) {
              high = ceil_tree[@intCast(right)];
            }
          }
          left = @divTrunc(left, 2);
          right = @divTrunc(right, 2);
        }
        digest = mix(digest, high);
        digest = mix(digest, low);
      }
      operation = operation + 1;
    }
    station = station + 1;
  }
  return digest;
}
