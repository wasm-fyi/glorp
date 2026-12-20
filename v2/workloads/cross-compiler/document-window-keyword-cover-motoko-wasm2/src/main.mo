import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Locates shortest keyword-multiset windows in classified document blocks with streaming frequency updates.
let terms = Prim.Array_init<Int32>(2048, 0);
let required = Prim.Array_init<Int32>(64, 0);
let seen = Prim.Array_init<Int32>(64, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var volume : Int32 = 0;
  while (volume < 26) {
    var pos : Int32 = 0;
    while (pos < 2048) {
      terms[toIndex(pos)] := (pos * 23 + (pos / 11) * 73 + volume * 19 + (pos / 91) * volume) % 64;
      pos := pos + 1;
    };
    var request : Int32 = 0;
    while (request < 80) {
      var term : Int32 = 0;
      while (term < 64) {
        required[toIndex(term)] := 0;
        seen[toIndex(term)] := 0;
        term := term + 1;
      };
      var remaining : Int32 = 5 + request % 11;
      var size : Int32 = remaining;
      var keyword : Int32 = 0;
      while (keyword < size) {
        term := (request * 137 + keyword * 71 + (keyword / 3) * 31 + volume * 97) % 64;
        required[toIndex(term)] := required[toIndex(term)] + 1;
        keyword := keyword + 1;
      };
      var left : Int32 = 0;
      var right : Int32 = 0;
      var best : Int32 = 2049;
      var earliest : Int32 = 2048;
      while (right < 2048) {
        term := terms[toIndex(right)];
        if (seen[toIndex(term)] < required[toIndex(term)]) {
          remaining := remaining - 1;
        };
        seen[toIndex(term)] := seen[toIndex(term)] + 1;
        while (remaining == 0) {
          var length : Int32 = right - left + 1;
          if (length < best) {
            best := length;
            earliest := left;
          };
          term := terms[toIndex(left)];
          seen[toIndex(term)] := seen[toIndex(term)] - 1;
          if (seen[toIndex(term)] < required[toIndex(term)]) {
            remaining := remaining + 1;
          };
          left := left + 1;
        };
        right := right + 1;
      };
      digest := mix(digest, earliest);
      digest := mix(digest, best);
      request := request + 1;
    };
    volume := volume + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
