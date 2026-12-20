import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Computes exact nearest-hub squared distances with separable one-dimensional lower envelopes.
let base_map = Prim.Array_init<Int32>(3072, 0);
let horizontal = Prim.Array_init<Int32>(3072, 0);
let result_map = Prim.Array_init<Int32>(3072, 0);
let ridge = Prim.Array_init<Int32>(64, 0);
let boundary = Prim.Array_init<Int32>(64, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var district : Int32 = 0;
  while (district < 22) {
    var x : Int32 = 0;
    while (x < 3072) {
      base_map[toIndex(x)] := 16384;
      if ((x * 97 + (x / 29) * 43 + 17 * district) % 199 < 4) {
        base_map[toIndex(x)] := 0;
      };
      x := x + 1;
    };
    var axis : Int32 = 0;
    while (axis < 2) {
      var lines : Int32 = 48;
      var span : Int32 = 64;
      var stride : Int32 = 1;
      if (axis == 1) {
        lines := 64;
        span := 48;
        stride := 64;
      };
      var line_id : Int32 = 0;
      while (line_id < lines) {
        var origin : Int32 = line_id * 64;
        if (axis == 1) {
          origin := line_id;
        };
        var size : Int32 = 1;
        ridge[toIndex(0)] := 0;
        boundary[toIndex(0)] := -16384;
        var pos : Int32 = 1;
        while (pos < span) {
          var p : Int32 = origin + pos * stride;
          var current : Int32 = base_map[toIndex(p)];
          if (axis == 1) {
            current := horizontal[toIndex(p)];
          };
          var start_at : Int32 = 0;
          var searching : Int32 = 1;
          while (searching > 0) {
            var prior : Int32 = ridge[toIndex(size - 1)];
            var q : Int32 = origin + prior * stride;
            var previous : Int32 = base_map[toIndex(q)];
            if (axis == 1) {
              previous := horizontal[toIndex(q)];
            };
            var numerator : Int32 = current + pos * pos - previous - prior * prior;
            var denominator : Int32 = 2 * (pos - prior);
            start_at := numerator / denominator;
            if (numerator > 0 and numerator % denominator > 0) {
              start_at := start_at + 1;
            };
            if (start_at > boundary[toIndex(size - 1)]) {
              searching := 0;
            } else {
              size := size - 1;
            };
          };
          ridge[toIndex(size)] := pos;
          boundary[toIndex(size)] := start_at;
          size := size + 1;
          pos := pos + 1;
        };
        var v : Int32 = 0;
        pos := 0;
        while (pos < span) {
          var next_id : Int32 = v + 1;
          var choosing : Int32 = 1;
          while (next_id < size and choosing > 0) {
            if (boundary[toIndex(next_id)] <= pos) {
              v := next_id;
              next_id := next_id + 1;
            } else {
              choosing := 0;
            };
          };
          var source_id : Int32 = ridge[toIndex(v)];
          var delta : Int32 = pos - source_id;
          var q : Int32 = origin + source_id * stride;
          var p : Int32 = origin + pos * stride;
          if (axis == 0) {
            horizontal[toIndex(p)] := base_map[toIndex(q)] + delta * delta;
          } else {
            result_map[toIndex(p)] := horizontal[toIndex(q)] + delta * delta;
          };
          pos := pos + 1;
        };
        line_id := line_id + 1;
      };
      axis := axis + 1;
    };
    x := 0;
    while (x < 3072) {
      digest := mix(digest, result_map[toIndex(x)]);
      x := x + 1;
    };
    district := district + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
