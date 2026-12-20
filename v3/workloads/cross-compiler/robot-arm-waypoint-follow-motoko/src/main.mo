import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Tracks planar waypoints with a three-link arm using discrete coordinate descent and joint-motion costs.
func arm_sine(angle : Int32) : Int32 {
  var q : Int32 = (angle + 72) % 24;
  var sign : Int32 = 1;
  if (q >= 12) {
    q := q - 12;
    sign := -1;
  };
  if (q > 6) {
    q := 12 - q;
  };
  var y : Int32 = 0;
  if (q == 1) {
    y := 265;
  } else if (q == 2) {
    y := 512;
  } else if (q == 3) {
    y := 724;
  } else if (q == 4) {
    y := 887;
  } else if (q == 5) {
    y := 989;
  } else if (q == 6) {
    y := 1024;
  };
  return sign * y;
};
func arm_error(first : Int32, second : Int32, last : Int32, x : Int32, y : Int32) : Int32 {
  var a1 : Int32 = first;
  var a2 : Int32 = first + second;
  var a3 : Int32 = first + second + last;
  var dx : Int32 = (arm_sine(a1 + 6) * 83 + arm_sine(a2 + 6) * 61 + arm_sine(a3 + 6) * 43) / 1024 - x;
  var dy : Int32 = (arm_sine(a1) * 83 + arm_sine(a2) * 61 + arm_sine(a3) * 43) / 1024 - y;
  return dx * dx + dy * dy;
};
func benchmark() : Int {
  var digest : Int32 = 17;
  var cell : Int32 = 0;
  while (cell < 34) {
    var a : Int32 = 0;
    var b : Int32 = 0;
    var c : Int32 = 0;
    var waypoint : Int32 = 0;
    while (waypoint < 160) {
      var x : Int32 = (waypoint * 71 + (waypoint / 17) * 19 + cell * 83) % 273 - 136;
      var y : Int32 = (waypoint * 119 + (waypoint / 11) * 31 + cell * 53) % 273 - 136;
      var error_value : Int32 = arm_error(a, b, c, x, y);
      var trial : Int32 = 0;
      while (trial < 9) {
        var candidate : Int32 = 0;
        var winner : Int32 = 0;
        var best : Int32 = error_value;
        while (candidate < 6) {
          var direction : Int32 = 1;
          if (candidate % 2 == 0) {
            direction := -1;
          };
          var aa : Int32 = a;
          var bb : Int32 = b;
          var cc : Int32 = c;
          if (candidate < 2) {
            aa := a + direction;
          } else if (candidate < 4) {
            bb := b + direction;
          } else {
            cc := c + direction;
          };
          var score : Int32 = arm_error(aa, bb, cc, x, y) + 1;
          if (score < best) {
            best := score;
            winner := candidate + 1;
          };
          candidate := candidate + 1;
        };
        if (winner > 0) {
          var adjustment : Int32 = 1;
          if (winner % 2 == 1) {
            adjustment := -1;
          };
          if (winner <= 2) {
            a := (a + 24 + adjustment) % 24;
          } else if (winner <= 4) {
            b := (b + 24 + adjustment) % 24;
          } else {
            c := (c + 24 + adjustment) % 24;
          };
          error_value := best - 1;
        } else {
          trial := 9;
        };
        trial := trial + 1;
      };
      digest := mix(digest, a * 576 + b * 24 + c);
      digest := mix(digest, error_value);
      waypoint := waypoint + 1;
    };
    cell := cell + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
