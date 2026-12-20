import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Rasterizes deterministic polygonal glyph outlines with scanline edge intersections and even-odd supersampling.
let vertices_x = Prim.Array_init<Int32>(20, 0);
let vertices_y = Prim.Array_init<Int32>(20, 0);
let crossings = Prim.Array_init<Int32>(20, 0);
let coverage = Prim.Array_init<Int32>(64, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var glyph : Int32 = 0;
  while (glyph < 48) {
    var vertex : Int32 = 0;
    while (vertex < 20) {
      var x : Int32 = 18 + ((vertex * 37 + glyph * 17) % 29);
      var y : Int32 = 8 + ((vertex * 73 + glyph * 23) % 112);
      if (vertex % 10 >= 5) {
        x := 102 - x;
      };
      vertices_x[toIndex(vertex)] := x;
      vertices_y[toIndex(vertex)] := y;
      vertex := vertex + 1;
    };
    var row : Int32 = 0;
    while (row < 64) {
      var col : Int32 = 0;
      while (col < 64) {
        coverage[toIndex(col)] := 0;
        col := col + 1;
      };
      var subpixel : Int32 = 0;
      while (subpixel < 2) {
        var position : Int32 = 2 * row + subpixel;
        var n : Int32 = 0;
        vertex := 0;
        while (vertex < 20) {
          var next_vertex : Int32 = vertex + 1;
          if (vertex % 10 == 9) {
            next_vertex := vertex - 9;
          };
          var low : Int32 = vertex;
          var high : Int32 = next_vertex;
          if (vertices_y[toIndex(low)] > vertices_y[toIndex(high)]) {
            low := next_vertex;
            high := vertex;
          };
          var y_low : Int32 = vertices_y[toIndex(low)];
          var y_high : Int32 = vertices_y[toIndex(high)];
          if (position >= y_low and position < y_high) {
            var x_low : Int32 = vertices_x[toIndex(low)];
            var x_high : Int32 = vertices_x[toIndex(high)];
            var dy : Int32 = y_high - y_low;
            var numerator : Int32 = x_low * (y_high - position) + x_high * (position - y_low);
            var crossing : Int32 = numerator / dy;
            var slot : Int32 = n;
            var moving : Int32 = 1;
            while (slot > 0 and moving > 0) {
              if (crossings[toIndex(slot - 1)] > crossing) {
                crossings[toIndex(slot)] := crossings[toIndex(slot - 1)];
                slot := slot - 1;
              } else {
                moving := 0;
              };
            };
            crossings[toIndex(slot)] := crossing;
            n := n + 1;
          };
          vertex := vertex + 1;
        };
        var pair_index : Int32 = 0;
        while (pair_index + 1 < n) {
          var px : Int32 = crossings[toIndex(pair_index)];
          var stop : Int32 = crossings[toIndex(pair_index + 1)];
          while (px < stop) {
            col := px / 2;
            coverage[toIndex(col)] := coverage[toIndex(col)] + 1;
            px := px + 1;
          };
          pair_index := pair_index + 2;
        };
        subpixel := subpixel + 1;
      };
      col := 0;
      while (col < 64) {
        digest := mix(digest, coverage[toIndex(col)]);
        col := col + 1;
      };
      row := row + 1;
    };
    glyph := glyph + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
