var depth: [2304]i32 = @splat(0);
var materials: [2304]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Rasterizes projected triangles at pixel centers using integer edges and interpolated depth.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var render_id: i32 = 0;
  while (render_id < 16) {
    var cell: i32 = 0;
    while (cell < 2304) {
      depth[@intCast(cell)] = 65536;
      materials[@intCast(cell)] = 0;
      cell = cell + 1;
    }
    var triangle: i32 = 0;
    while (triangle < 160) {
      const x0: i32 = @rem(((triangle * 97) + (render_id * 59)), 190);
      const x1: i32 = (x0 + 3) + @rem(((triangle * 31) + (render_id * 17)), 34);
      const x2: i32 = x0 + @rem(((triangle * 71) + (render_id * 19)), 37);
      const y0: i32 = @rem(((triangle * 43) + (render_id * 71)), 190);
      const y1: i32 = y0 + @rem(((triangle * 83) + (render_id * 13)), 39);
      const y2: i32 = (y0 + 3) + @rem(((triangle * 59) + (render_id * 29)), 32);
      const z0: i32 = 32 + @rem(((triangle * 71) + (render_id * 31)), 919);
      const z1: i32 = 32 + @rem(((triangle * 59) + (render_id * 53)), 919);
      const z2: i32 = 32 + @rem(((triangle * 131) + (render_id * 13)), 919);
      var right: i32 = x1;
      if (x2 > right) {
        right = x2;
      }
      var bottom: i32 = y1;
      if (y2 > bottom) {
        bottom = y2;
      }
      var area: i32 = ((x1 - x0) * (y2 - y0)) - ((y1 - y0) * (x2 - x0));
      if (area != 0) {
        var direction: i32 = 1;
        if (area < 0) {
          area = 0 - area;
          direction = (-1);
        }
        var y: i32 = @divTrunc(y0, 4);
        while ((y < 48 and ((y * 4) + 2) <= bottom)) {
          var x: i32 = @divTrunc(x0, 4);
          while ((x < 48 and ((x * 4) + 2) <= right)) {
            const test_x: i32 = (x * 4) + 2;
            const test_y: i32 = (y * 4) + 2;
            const w0: i32 = (((x2 - x1) * (test_y - y1)) - ((y2 - y1) * (test_x - x1))) * direction;
            const w1: i32 = (((x0 - x2) * (test_y - y2)) - ((y0 - y2) * (test_x - x2))) * direction;
            const w2: i32 = (area - w0) - w1;
            if ((w0 >= 0 and w1 >= 0 and w2 >= 0)) {
              cell = (y * 48) + x;
              const estimated: i32 = @divTrunc((((w0 * z0) + (w1 * z1)) + (w2 * z2)), area);
              if (estimated < depth[@intCast(cell)]) {
                depth[@intCast(cell)] = estimated;
                materials[@intCast(cell)] = 1 + @rem(((triangle * 31) + (render_id * 17)), 79);
              }
            }
            x = x + 1;
          }
          y = y + 1;
        }
      }
      triangle = triangle + 1;
    }
    cell = 0;
    while (cell < 2304) {
      if (materials[@intCast(cell)] > 0) {
        digest = mix(digest, cell);
        digest = mix(digest, ((materials[@intCast(cell)] * 1024) + depth[@intCast(cell)]));
      }
      cell = cell + 1;
    }
    render_id = render_id + 1;
  }
  return digest;
}
