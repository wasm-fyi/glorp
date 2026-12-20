import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Binarizes unevenly illuminated document scans using integral sums, local variances and row run lengths.
let summed = Prim.Array_init<Int32>(6305, 0);
let squared = Prim.Array_init<Int32>(6305, 0);
let sampled = Prim.Array_init<Int32>(6144, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var scan_id : Int32 = 0;
  while (scan_id < 32) {
    var x : Int32 = 0;
    while (x < 97) {
      summed[toIndex(x)] := 0;
      squared[toIndex(x)] := 0;
      x := x + 1;
    };
    var y : Int32 = 0;
    while (y < 64) {
      var row_sum : Int32 = 0;
      var row_square : Int32 = 0;
      summed[toIndex((y + 1) * 97)] := 0;
      squared[toIndex((y + 1) * 97)] := 0;
      x := 0;
      while (x < 96) {
        var pixel : Int32 = 126 + (x * 13 + 19 * (y / 11) + 7 * scan_id) % 113;
        if ((x + y * 7 + (scan_id / 2) * 13) % 31 < 8) {
          pixel := pixel / 3 + (x * y) % 19;
        };
        sampled[toIndex(y * 96 + x)] := pixel;
        row_sum := row_sum + pixel;
        row_square := row_square + pixel * pixel;
        summed[toIndex((y + 1) * 97 + x + 1)] := row_sum + summed[toIndex(y * 97 + x + 1)];
        squared[toIndex((y + 1) * 97 + x + 1)] := row_square + squared[toIndex(y * 97 + x + 1)];
        x := x + 1;
      };
      y := y + 1;
    };
    y := 0;
    while (y < 64) {
      x := 0;
      var run : Int32 = 0;
      while (x < 96) {
        var left : Int32 = 0;
        var right : Int32 = 96;
        var top : Int32 = 0;
        var bottom : Int32 = 64;
        if (x >= 5) {
          left := x - 5;
        };
        if (x < 90) {
          right := x + 6;
        };
        if (y >= 4) {
          top := y - 4;
        };
        if (y < 59) {
          bottom := y + 5;
        };
        var area : Int32 = (right - left) * (bottom - top);
        var ul : Int32 = top * 97 + left;
        var ur : Int32 = top * 97 + right;
        var ll : Int32 = bottom * 97 + left;
        var lr : Int32 = bottom * 97 + right;
        var local_sum : Int32 = summed[toIndex(lr)] + summed[toIndex(ul)] - summed[toIndex(ur)] - summed[toIndex(ll)];
        var local_square : Int32 = squared[toIndex(lr)] + squared[toIndex(ul)] - squared[toIndex(ur)] - squared[toIndex(ll)];
        var avg : Int32 = local_sum / area;
        var spread : Int32 = local_square / area - avg * avg;
        var cut : Int32 = avg - 9;
        if (spread > 2600) {
          cut := avg - 18;
        };
        if (sampled[toIndex(y * 96 + x)] < cut) {
          run := run + 1;
        } else if (run > 0) {
          digest := mix(digest, (x - run) * 128 + run);
          run := 0;
        };
        x := x + 1;
      };
      if (run > 0) {
        digest := mix(digest, (96 - run) * 128 + run);
      };
      digest := mix(digest, 16384 + y);
      y := y + 1;
    };
    scan_id := scan_id + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
