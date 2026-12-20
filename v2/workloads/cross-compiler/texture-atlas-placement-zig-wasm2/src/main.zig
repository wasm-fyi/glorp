var columns: [384]i32 = @splat(0);
var bounds: [4]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&columns, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Packs sprite rectangles into texture pages by skyline search with rotation and contact-based tie-breaking.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var atlas: i32 = 0;
  while (atlas < 12) {
    resetWorkingSet();
    var x: i32 = 384;
    var page: i32 = 0;
    while (page < 4) {
      bounds[@intCast(page)] = 0;
      page = page + 1;
    }
    var sprite: i32 = 0;
    while (sprite < 120) {
      const natural_w: i32 = 5 + @rem((((sprite * 71) + (@divTrunc(sprite, 9) * 19)) + (atlas * 31)), 29);
      const natural_h: i32 = 4 + @rem((((sprite * 31) + (@divTrunc(sprite, 11) * 47)) + (atlas * 17)), 31);
      var winner_page: i32 = 4;
      var winner_x: i32 = 0;
      var winner_y: i32 = 0;
      var winner_w: i32 = 0;
      var winner_h: i32 = 0;
      var best: i32 = 999999;
      var contact: i32 = 999999;
      page = 0;
      while (page < 4) {
        var rotate: i32 = 0;
        while (rotate < 2) {
          var width: i32 = natural_w;
          var height: i32 = natural_h;
          if (rotate == 1) {
            width = natural_h;
            height = natural_w;
          }
          x = 0;
          while ((x + width) <= 96) {
            const base: i32 = (page * 96) + x;
            var y: i32 = 0;
            var sum: i32 = 0;
            var col: i32 = 0;
            while (col < width) {
              const level: i32 = columns[@intCast((base + col))];
              if (level > y) {
                y = level;
              }
              sum = sum + level;
              col = col + 1;
            }
            const top: i32 = y + height;
            const gap: i32 = (width * y) - sum;
            if ((top <= 384 and (top < best or (top == best and gap < contact)))) {
              best = top;
              contact = gap;
              winner_page = page;
              winner_x = x;
              winner_y = y;
              winner_w = width;
              winner_h = height;
            }
            x = x + 4;
          }
          rotate = rotate + 1;
        }
        page = page + 1;
      }
      digest = mix(digest, winner_page);
      if (winner_page < 4) {
        digest = mix(digest, winner_x);
        digest = mix(digest, winner_y);
        digest = mix(digest, ((winner_w * 64) + winner_h));
        var col: i32 = 0;
        while (col < winner_w) {
          columns[@intCast((((winner_page * 96) + winner_x) + col))] = best;
          col = col + 1;
        }
        if (best > bounds[@intCast(winner_page)]) {
          bounds[@intCast(winner_page)] = best;
        }
      }
      sprite = sprite + 1;
    }
    page = 0;
    while (page < 4) {
      digest = mix(digest, bounds[@intCast(page)]);
      page = page + 1;
    }
    atlas = atlas + 1;
  }
  return digest;
}
