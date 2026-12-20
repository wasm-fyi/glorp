import Prim "mo:⛔";

func toIndex(n : Int) : Nat { assert n >= 0; Prim.abs(n) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int, value : Int) : Int {
  return (digest * 31 + value) % 16777213;
};

// Greedy LZSS over a 256-byte window with 4..31 byte overlapping matches.
let input = Prim.Array_init<Int>(4096, 0);
let output = Prim.Array_init<Int>(4096, 0);
let tokens = Prim.Array_init<Int>(8192, 0);
func benchmark() : Int {
  var digest : Int = 17;
  var batch : Int = 0;
  while (batch < 10) {
    var i : Int = 0;
    while (i < 4096) {
      var channel : Int = (i / 19) % 6;
      input[toIndex(i)] := ((i % 19) * 59 + channel * 41 + batch) % 251;
      if (i % 277 < 11) {
        input[toIndex(i)] := (i * 199 + batch * 143) % 251;
      };
      i := i + 1;
    };
    i := 0;
    var used : Int = 0;
    while (i < 4096) {
      var best : Int = 3;
      var offset : Int = 0;
      var distance : Int = 1;
      while (distance <= 256 and distance <= i) {
        if (input[toIndex(i - distance)] == input[toIndex(i)]) {
          var length : Int = 1;
          while (length < 31 and i + length < 4096 and input[toIndex(i + length - distance)] == input[toIndex(i + length)]) {
            length := length + 1;
          };
          if (length > best) {
            best := length;
            offset := distance;
          };
        };
        distance := distance + 1;
      };
      if (offset == 0) {
        tokens[toIndex(used)] := input[toIndex(i)];
        used := used + 1;
        i := i + 1;
      } else {
        tokens[toIndex(used)] := 256 + best;
        tokens[toIndex(used + 1)] := offset;
        used := used + 2;
        i := i + best;
      };
    };
    var pos : Int = 0;
    i := 0;
    while (i < used) {
      var token : Int = tokens[toIndex(i)];
      digest := mix(digest, token);
      i := i + 1;
      if (token < 256) {
        output[toIndex(pos)] := token;
        pos := pos + 1;
      } else {
        var distance : Int = tokens[toIndex(i)];
        digest := mix(digest, distance);
        i := i + 1;
        var left : Int = token - 256;
        while (left > 0) {
          output[toIndex(pos)] := output[toIndex(pos - distance)];
          pos := pos + 1;
          left := left - 1;
        };
      };
    };
    if (pos != 4096) {
      return -1;
    };
    i := 0;
    while (i < pos) {
      if (output[toIndex(i)] != input[toIndex(i)]) {
        return -1;
      };
      digest := mix(digest, output[toIndex(i)]);
      i := i + 1;
    };
    batch := batch + 1;
  };
  return digest;
};
Prim.debugPrint(debug_show Prim.abs(benchmark()));
