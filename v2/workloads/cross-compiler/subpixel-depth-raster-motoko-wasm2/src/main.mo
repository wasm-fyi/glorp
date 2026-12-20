import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Rasterizes projected triangles at pixel centers using integer edges and interpolated depth.
let depth = Prim.Array_init<Int32>(2304, 0);
let materials = Prim.Array_init<Int32>(2304, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var render_id : Int32 = 0;
  while (render_id < 16) {
    var cell : Int32 = 0;
    while (cell < 2304) {
      depth[toIndex(cell)] := 65536;
      materials[toIndex(cell)] := 0;
      cell := cell + 1;
    };
    var triangle : Int32 = 0;
    while (triangle < 160) {
      var x0 : Int32 = (triangle * 97 + render_id * 59) % 190;
      var x1 : Int32 = x0 + 3 + (triangle * 31 + render_id * 17) % 34;
      var x2 : Int32 = x0 + (triangle * 71 + render_id * 19) % 37;
      var y0 : Int32 = (triangle * 43 + render_id * 71) % 190;
      var y1 : Int32 = y0 + (triangle * 83 + render_id * 13) % 39;
      var y2 : Int32 = y0 + 3 + (triangle * 59 + render_id * 29) % 32;
      var z0 : Int32 = 32 + (triangle * 71 + render_id * 31) % 919;
      var z1 : Int32 = 32 + (triangle * 59 + render_id * 53) % 919;
      var z2 : Int32 = 32 + (triangle * 131 + render_id * 13) % 919;
      var right : Int32 = x1;
      if (x2 > right) {
        right := x2;
      };
      var bottom : Int32 = y1;
      if (y2 > bottom) {
        bottom := y2;
      };
      var area : Int32 = (x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0);
      if (area != 0) {
        var direction : Int32 = 1;
        if (area < 0) {
          area := 0 - area;
          direction := -1;
        };
        var y : Int32 = y0 / 4;
        while (y < 48 and y * 4 + 2 <= bottom) {
          var x : Int32 = x0 / 4;
          while (x < 48 and x * 4 + 2 <= right) {
            var test_x : Int32 = x * 4 + 2;
            var test_y : Int32 = y * 4 + 2;
            var w0 : Int32 = ((x2 - x1) * (test_y - y1) - (y2 - y1) * (test_x - x1)) * direction;
            var w1 : Int32 = ((x0 - x2) * (test_y - y2) - (y0 - y2) * (test_x - x2)) * direction;
            var w2 : Int32 = area - w0 - w1;
            if (w0 >= 0 and w1 >= 0 and w2 >= 0) {
              cell := y * 48 + x;
              var estimated : Int32 = (w0 * z0 + w1 * z1 + w2 * z2) / area;
              if (estimated < depth[toIndex(cell)]) {
                depth[toIndex(cell)] := estimated;
                materials[toIndex(cell)] := 1 + (triangle * 31 + render_id * 17) % 79;
              };
            };
            x := x + 1;
          };
          y := y + 1;
        };
      };
      triangle := triangle + 1;
    };
    cell := 0;
    while (cell < 2304) {
      if (materials[toIndex(cell)] > 0) {
        digest := mix(digest, cell);
        digest := mix(digest, materials[toIndex(cell)] * 1024 + depth[toIndex(cell)]);
      };
      cell := cell + 1;
    };
    render_id := render_id + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
