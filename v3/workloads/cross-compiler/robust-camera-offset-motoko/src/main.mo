import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Estimates camera translation from sparse feature correspondences with bounded-consensus scoring and a robust refinement.
let delta_x = Prim.Array_init<Int32>(288, 0);
let delta_y = Prim.Array_init<Int32>(288, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var frame : Int32 = 0;
  while (frame < 34) {
    var original_x : Int32 = (frame * 17 + 41) % 73 - 36;
    var original_y : Int32 = (frame * 19 + 71) % 85 - 42;
    var i : Int32 = 0;
    while (i < 288) {
      var nx : Int32 = (i * 37 + frame * 31 + (i / 17) * 19) % 11 - 5;
      var ny : Int32 = (i * 47 + frame * 43 + (i / 19) * 31) % 13 - 6;
      if ((i * 71 + frame * 13) % 97 < 27) {
        nx := (i * 71 + frame * 13) % 119 - 59;
        ny := (i * 37 + frame * 73) % 139 - 69;
      };
      delta_x[toIndex(i)] := original_x + nx;
      delta_y[toIndex(i)] := original_y + ny;
      i := i + 1;
    };
    var trial : Int32 = 0;
    var inlier_best : Int32 = 0;
    var cost_best : Int32 = 10000000;
    var pick_x : Int32 = 0;
    var pick_y : Int32 = 0;
    while (trial < 80) {
      var candidate : Int32 = (trial * 71 + frame * 31) % 288;
      var x : Int32 = delta_x[toIndex(candidate)];
      var y : Int32 = delta_y[toIndex(candidate)];
      var count : Int32 = 0;
      var cost : Int32 = 0;
      i := 0;
      while (i < 288) {
        var dx : Int32 = delta_x[toIndex(i)] - x;
        var dy : Int32 = delta_y[toIndex(i)] - y;
        var error_value : Int32 = dx * dx + dy * dy;
        if (error_value <= 113) {
          count := count + 1;
          cost := cost + error_value;
        };
        i := i + 1;
      };
      if (count > inlier_best or (count == inlier_best and cost < cost_best)) {
        inlier_best := count;
        cost_best := cost;
        pick_x := x;
        pick_y := y;
      };
      trial := trial + 1;
    };
    var sum_x : Int32 = 0;
    var sum_y : Int32 = 0;
    i := 0;
    while (i < 288) {
      var x : Int32 = delta_x[toIndex(i)];
      var y : Int32 = delta_y[toIndex(i)];
      var dx : Int32 = x - pick_x;
      var dy : Int32 = y - pick_y;
      if (dx * dx + dy * dy <= 113) {
        sum_x := sum_x + x;
        sum_y := sum_y + y;
      };
      i := i + 1;
    };
    var center_x : Int32 = sum_x / inlier_best;
    var center_y : Int32 = sum_y / inlier_best;
    digest := mix(digest, center_x + 1024);
    digest := mix(digest, center_y + 1024);
    digest := mix(digest, inlier_best);
    digest := mix(digest, cost_best);
    frame := frame + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
