import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Computes directional terrain shadows and direct solar exposure from integer horizon envelopes.
let ground = Prim.Array_init<Int32>(3072, 0);
let exposed = Prim.Array_init<Int32>(3072, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var latitude : Int32 = 0;
  while (latitude < 24) {
    var pos : Int32 = 0;
    while (pos < 3072) {
      var x : Int32 = pos % 64;
      var y : Int32 = pos / 64;
      ground[toIndex(pos)] := 45 + ((x / 5) * (y / 7) * 19 + latitude * 53) % 173 + (x * 31 + y * 13 + latitude * 37) % 57;
      exposed[toIndex(pos)] := 0;
      pos := pos + 1;
    };
    var direction : Int32 = 0;
    while (direction < 4) {
      var slope : Int32 = 3 + (direction * 13 + latitude * 19) % 27;
      var lines : Int32 = 48;
      var steps : Int32 = 64;
      if (direction > 1) {
        lines := 64;
        steps := 48;
      };
      var line_id : Int32 = 0;
      while (line_id < lines) {
        var step_id : Int32 = 0;
        var skyline : Int32 = 0;
        while (step_id < steps) {
          pos := line_id * 64 + step_id;
          if (direction == 1) {
            pos := line_id * 64 + 63 - step_id;
          } else if (direction == 2) {
            pos := 64 * step_id + line_id;
          } else if (direction == 3) {
            pos := 64 * (47 - step_id) + line_id;
          };
          var projection : Int32 = ground[toIndex(pos)] * 16 + slope * step_id;
          if (projection >= skyline) {
            exposed[toIndex(pos)] := exposed[toIndex(pos)] + 20 + slope;
            skyline := projection;
          };
          step_id := step_id + 1;
        };
        line_id := line_id + 1;
      };
      direction := direction + 1;
    };
    pos := 0;
    while (pos < 3072) {
      digest := mix(digest, exposed[toIndex(pos)]);
      pos := pos + 1;
    };
    latitude := latitude + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
