var vertices_x: [20]i32 = @splat(0);
var vertices_y: [20]i32 = @splat(0);
var crossings: [20]i32 = @splat(0);
var coverage: [64]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Rasterizes deterministic polygonal glyph outlines with scanline edge intersections and even-odd supersampling.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var glyph: i32 = 0;
  while (glyph < 48) {
    var vertex: i32 = 0;
    while (vertex < 20) {
      var x: i32 = 18 + @rem(((vertex * 37) + (glyph * 17)), 29);
      const y: i32 = 8 + @rem(((vertex * 73) + (glyph * 23)), 112);
      if (@rem(vertex, 10) >= 5) {
        x = 102 - x;
      }
      vertices_x[@intCast(vertex)] = x;
      vertices_y[@intCast(vertex)] = y;
      vertex = vertex + 1;
    }
    var row: i32 = 0;
    while (row < 64) {
      var col: i32 = 0;
      while (col < 64) {
        coverage[@intCast(col)] = 0;
        col = col + 1;
      }
      var subpixel: i32 = 0;
      while (subpixel < 2) {
        const position: i32 = (2 * row) + subpixel;
        var n: i32 = 0;
        vertex = 0;
        while (vertex < 20) {
          var next_vertex: i32 = vertex + 1;
          if (@rem(vertex, 10) == 9) {
            next_vertex = vertex - 9;
          }
          var low: i32 = vertex;
          var high: i32 = next_vertex;
          if (vertices_y[@intCast(low)] > vertices_y[@intCast(high)]) {
            low = next_vertex;
            high = vertex;
          }
          const y_low: i32 = vertices_y[@intCast(low)];
          const y_high: i32 = vertices_y[@intCast(high)];
          if ((position >= y_low and position < y_high)) {
            const x_low: i32 = vertices_x[@intCast(low)];
            const x_high: i32 = vertices_x[@intCast(high)];
            const dy: i32 = y_high - y_low;
            const numerator: i32 = (x_low * (y_high - position)) + (x_high * (position - y_low));
            const crossing: i32 = @divTrunc(numerator, dy);
            var slot: i32 = n;
            var moving: i32 = 1;
            while ((slot > 0 and moving > 0)) {
              if (crossings[@intCast((slot - 1))] > crossing) {
                crossings[@intCast(slot)] = crossings[@intCast((slot - 1))];
                slot = slot - 1;
              } else {
                moving = 0;
              }
            }
            crossings[@intCast(slot)] = crossing;
            n = n + 1;
          }
          vertex = vertex + 1;
        }
        var pair_index: i32 = 0;
        while ((pair_index + 1) < n) {
          var px: i32 = crossings[@intCast(pair_index)];
          const stop: i32 = crossings[@intCast((pair_index + 1))];
          while (px < stop) {
            col = @divTrunc(px, 2);
            coverage[@intCast(col)] = coverage[@intCast(col)] + 1;
            px = px + 1;
          }
          pair_index = pair_index + 2;
        }
        subpixel = subpixel + 1;
      }
      col = 0;
      while (col < 64) {
        digest = mix(digest, coverage[@intCast(col)]);
        col = col + 1;
      }
      row = row + 1;
    }
    glyph = glyph + 1;
  }
  return digest;
}
