var occupancy: [3072]i32 = @splat(0);
var weight_map: [3072]i32 = @splat(0);
var feature_x: [176]i32 = @splat(0);
var feature_y: [176]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&occupancy, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Places map labels at candidate anchors while scoring overlap, viewport clipping and crowding.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var map_tile: i32 = 0;
  while (map_tile < 18) {
    resetWorkingSet();
    var pos: i32 = 0;
    while (pos < 3072) {
      const col: i32 = @rem(pos, 64);
      const row: i32 = @divTrunc(pos, 64);
      weight_map[@intCast(pos)] = @rem(((((col * 17) + (row * 29)) + (map_tile * 47)) + ((@divTrunc(col, 7) * @divTrunc(row, 5)) * 13)), 11);
      pos = pos + 1;
    }
    var feature: i32 = 0;
    while (feature < 176) {
      var x: i32 = @rem((((feature * 73) + ((@divTrunc(feature, 13) * map_tile) * 17)) + (map_tile * 19)), 64);
      var y: i32 = @rem((((feature * 31) + ((@divTrunc(feature, 11) * map_tile) * 17)) + (map_tile * 73)), 48);
      if (@rem((feature + map_tile), 5) < 3) {
        x = 21 + @rem(((feature * 97) + (map_tile * 17)), 24);
        y = 12 + @rem(((feature * 53) + (map_tile * 43)), 21);
      }
      feature_x[@intCast(feature)] = x;
      feature_y[@intCast(feature)] = y;
      occupancy[@intCast(((y * 64) + x))] = occupancy[@intCast(((y * 64) + x))] + 1;
      feature = feature + 1;
    }
    feature = 0;
    while (feature < 176) {
      const width: i32 = 4 + @rem(((feature * 13) + (map_tile * 17)), 18);
      const height: i32 = 2 + @rem(((feature * 43) + (map_tile * 31)), 5);
      var chosen: i32 = 8;
      var best_x: i32 = 0;
      var best_y: i32 = 0;
      var winning: i32 = 1000000;
      var anchor: i32 = 0;
      while (anchor < 8) {
        var left: i32 = feature_x[@intCast(feature)];
        var top: i32 = feature_y[@intCast(feature)];
        if (@rem(anchor, 4) == 0) {
          left = left + 2;
        } else if (@rem(anchor, 4) == 1) {
          left = (left - width) - 1;
        } else if (@rem(anchor, 4) == 2) {
          left = left - @divTrunc(width, 2);
        } else {
          left = left - @divTrunc(width, 3);
        }
        if (anchor < 4) {
          top = top + 1;
        } else {
          top = (top - height) - 1;
        }
        if ((left >= 0 and top >= 0 and (left + width) <= 64 and (top + height) <= 48)) {
          var score: i32 = anchor;
          var row: i32 = 0;
          while (row < height) {
            var col: i32 = 0;
            while (col < width) {
              pos = (((top + row) * 64) + left) + col;
              score = (score + weight_map[@intCast(pos)]) + (occupancy[@intCast(pos)] * 31);
              col = col + 1;
            }
            row = row + 1;
          }
          if (score < winning) {
            winning = score;
            chosen = anchor;
            best_x = left;
            best_y = top;
          }
        }
        anchor = anchor + 1;
      }
      digest = mix(digest, chosen);
      if (chosen < 8) {
        var row: i32 = 0;
        while (row < height) {
          var col: i32 = 0;
          while (col < width) {
            pos = (((best_y + row) * 64) + best_x) + col;
            occupancy[@intCast(pos)] = occupancy[@intCast(pos)] + 1;
            col = col + 1;
          }
          row = row + 1;
        }
        digest = mix(digest, winning);
        digest = mix(digest, ((best_y * 64) + best_x));
      }
      feature = feature + 1;
    }
    map_tile = map_tile + 1;
  }
  return digest;
}
