import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Simplifies dense survey tracks by recursive splitting with an L1-scaled point-to-line error bound.
let coordinates_y = Prim.Array_init<Int32>(512, 0);
let selected = Prim.Array_init<Int32>(512, 0);
let stack_left = Prim.Array_init<Int32>(512, 0);
let stack_right = Prim.Array_init<Int32>(512, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var survey : Int32 = 0;
  while (survey < 42) {
    var point : Int32 = 0;
    while (point < 512) {
      var phase : Int32 = (point * (3 + survey % 5)) % 190;
      if (phase >= 95) {
        phase := 190 - phase;
      };
      coordinates_y[toIndex(point)] := phase * (2 + (point / 113) % 3) + (point * 19 + survey * 23) % 27;
      selected[toIndex(point)] := 0;
      point := point + 1;
    };
    selected[toIndex(0)] := 1;
    selected[toIndex(511)] := 1;
    stack_left[toIndex(0)] := 0;
    stack_right[toIndex(0)] := 511;
    var depth : Int32 = 1;
    var tolerance : Int32 = 4 + survey % 14;
    while (depth > 0) {
      depth := depth - 1;
      var left : Int32 = stack_left[toIndex(depth)];
      var right : Int32 = stack_right[toIndex(depth)];
      var dy : Int32 = coordinates_y[toIndex(right)] - coordinates_y[toIndex(left)];
      var dx : Int32 = right - left;
      var scale : Int32 = dx + dy;
      if (dy < 0) {
        scale := dx - dy;
      };
      var furthest : Int32 = 0;
      var error_value : Int32 = scale * tolerance;
      point := left + 1;
      while (point < right) {
        var vertical : Int32 = coordinates_y[toIndex(point)] - coordinates_y[toIndex(left)];
        var cross : Int32 = vertical * dx - (point - left) * dy;
        if (cross < 0) {
          cross := 0 - cross;
        };
        if (cross > error_value) {
          error_value := cross;
          furthest := point;
        };
        point := point + 1;
      };
      if (furthest > 0) {
        selected[toIndex(furthest)] := 1;
        stack_left[toIndex(depth)] := left;
        stack_right[toIndex(depth)] := furthest;
        stack_left[toIndex(depth + 1)] := furthest;
        stack_right[toIndex(depth + 1)] := right;
        depth := depth + 2;
      };
    };
    point := 0;
    while (point < 512) {
      if (selected[toIndex(point)] == 1) {
        digest := mix(digest, point);
        digest := mix(digest, coordinates_y[toIndex(point)]);
      };
      point := point + 1;
    };
    survey := survey + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
