import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Clips survey mesh triangles to map tiles and accumulates conserved signed polygon area.
let x_points = Prim.Array_init<Int32>(12, 0);
let y_points = Prim.Array_init<Int32>(12, 0);
let next_x = Prim.Array_init<Int32>(12, 0);
let next_y = Prim.Array_init<Int32>(12, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var tile : Int32 = 0;
  while (tile < 28) {
    var triangle : Int32 = 0;
    while (triangle < 576) {
      var i : Int32 = 0;
      while (i < 3) {
        x_points[toIndex(i)] := (triangle * 173 + (triangle / 17) * i * 31 + tile * 13 + i * 137) % 384;
        y_points[toIndex(i)] := (triangle * 131 + (triangle / 19) * i * 17 + tile * 43 + i * 163) % 384;
        i := i + 1;
      };
      var count : Int32 = 3;
      var boundary : Int32 = 0;
      while (boundary < 4 and count > 0) {
        var clips : Int32 = 0;
        var axis : Int32 = boundary % 2;
        var cutoff : Int32 = 64;
        var direction : Int32 = 1;
        if (boundary > 1) {
          cutoff := 320;
          direction := -1;
        };
        i := 0;
        while (i < count) {
          var prior : Int32 = (i + count - 1) % count;
          var a : Int32 = x_points[toIndex(prior)];
          var b : Int32 = x_points[toIndex(i)];
          var av : Int32 = y_points[toIndex(prior)];
          var bv : Int32 = y_points[toIndex(i)];
          if (axis == 1) {
            a := y_points[toIndex(prior)];
            b := y_points[toIndex(i)];
            av := x_points[toIndex(prior)];
            bv := x_points[toIndex(i)];
          };
          var low : Int32 = (a - cutoff) * direction;
          var high : Int32 = (b - cutoff) * direction;
          if ((low < 0 and high >= 0) or (low >= 0 and high < 0)) {
            var other : Int32 = av + (bv - av) * (cutoff - a) / (b - a);
            if (axis == 0) {
              next_x[toIndex(clips)] := cutoff;
              next_y[toIndex(clips)] := other;
            } else {
              next_x[toIndex(clips)] := other;
              next_y[toIndex(clips)] := cutoff;
            };
            clips := clips + 1;
          };
          if (high >= 0) {
            next_x[toIndex(clips)] := x_points[toIndex(i)];
            next_y[toIndex(clips)] := y_points[toIndex(i)];
            clips := clips + 1;
          };
          i := i + 1;
        };
        i := 0;
        while (i < clips) {
          x_points[toIndex(i)] := next_x[toIndex(i)];
          y_points[toIndex(i)] := next_y[toIndex(i)];
          i := i + 1;
        };
        count := clips;
        boundary := boundary + 1;
      };
      var signed_area : Int32 = 0;
      i := 0;
      while (i < count) {
        var next_point : Int32 = (i + 1) % count;
        signed_area := signed_area + x_points[toIndex(i)] * y_points[toIndex(next_point)] - x_points[toIndex(next_point)] * y_points[toIndex(i)];
        i := i + 1;
      };
      if (signed_area < 0) {
        signed_area := 0 - signed_area;
      };
      digest := mix(digest, count);
      digest := mix(digest, signed_area);
      triangle := triangle + 1;
    };
    tile := tile + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
