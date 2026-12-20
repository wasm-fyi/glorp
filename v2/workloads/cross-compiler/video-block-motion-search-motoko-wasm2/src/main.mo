import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Searches displaced block candidates with a sum-of-absolute-differences cost and motion tie-breaking.
let first_frame = Prim.Array_init<Int32>(3072, 0);
let second_frame = Prim.Array_init<Int32>(3072, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var pair_id : Int32 = 0;
  while (pair_id < 18) {
    var sample : Int32 = 0;
    while (sample < 3072) {
      var y : Int32 = sample / 64;
      var x : Int32 = sample % 64;
      first_frame[toIndex(sample)] := (x * 97 + y * 131 + (x / 9) * (y / 7) * 43 + pair_id * 19) % 256;
      sample := sample + 1;
    };
    sample := 0;
    while (sample < 3072) {
      var y : Int32 = sample / 64;
      var x : Int32 = sample % 64;
      var sx : Int32 = (x + 64 + (x / 21) * 2 - pair_id % 5 - 1) % 64;
      var sy : Int32 = (y + 48 + (y / 17) * 3 - pair_id % 7 - 1) % 48;
      second_frame[toIndex(sample)] := (first_frame[toIndex(sy * 64 + sx)] + (sample * 17 + pair_id * 19) % 7) % 256;
      sample := sample + 1;
    };
    var y : Int32 = 4;
    while (y < 36) {
      var x : Int32 = 4;
      while (x < 52) {
        var vertical : Int32 = 0;
        var winner : Int32 = 100000;
        var mv : Int32 = 0;
        while (vertical < 9) {
          var horizontal : Int32 = 0;
          while (horizontal < 9) {
            var fx : Int32 = x + horizontal - 4;
            var fy : Int32 = y + vertical - 4;
            var error_value : Int32 = 0;
            var j : Int32 = 0;
            while (j < 8) {
              var i : Int32 = 0;
              while (i < 8) {
                var diff : Int32 = first_frame[toIndex((fy + j) * 64 + fx + i)] - second_frame[toIndex((y + j) * 64 + x + i)];
                if (diff < 0) {
                  diff := 0 - diff;
                };
                error_value := error_value + diff;
                i := i + 1;
              };
              j := j + 1;
            };
            var dx : Int32 = horizontal - 4;
            var dy : Int32 = vertical - 4;
            error_value := error_value * 17 + dx * dx + dy * dy;
            if (error_value < winner) {
              winner := error_value;
              mv := 9 * vertical + horizontal;
            };
            horizontal := horizontal + 1;
          };
          vertical := vertical + 1;
        };
        digest := mix(digest, mv);
        digest := mix(digest, winner);
        x := x + 8;
      };
      y := y + 8;
    };
    pair_id := pair_id + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
