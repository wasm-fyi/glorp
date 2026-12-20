import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Replays tiled memory traffic through a four-way write-back cache with per-set tree pseudo-LRU.
let tags = Prim.Array_init<Int32>(256, 0);
let dirty = Prim.Array_init<Int32>(256, 0);
let ages = Prim.Array_init<Int32>(64, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var trace_id : Int32 = 0;
  while (trace_id < 32) {
    var line : Int32 = 0;
    while (line < 256) {
      tags[toIndex(line)] := -1;
      dirty[toIndex(line)] := 0;
      line := line + 1;
    };
    var set_id : Int32 = 0;
    while (set_id < 64) {
      ages[toIndex(set_id)] := 0;
      set_id := set_id + 1;
    };
    var misses : Int32 = 0;
    var flushes : Int32 = 0;
    var request : Int32 = 0;
    while (request < 12288) {
      var row : Int32 = request / 192;
      var col : Int32 = request % 192;
      var address : Int32 = ((row % 12) * 193 + (col / 24) * 31 + trace_id * 17) * 64;
      if (col % 7 < 3) {
        address := ((row * 97 + col * 83 + trace_id * 61) % 4096) * 64;
      };
      var block : Int32 = address / 64;
      set_id := block % 64;
      var tag : Int32 = block / 64;
      var based : Int32 = 4 * set_id;
      var selected : Int32 = 4;
      var way : Int32 = 0;
      while (way < 4) {
        if (tags[toIndex(based + way)] == tag) {
          selected := way;
        };
        way := way + 1;
      };
      var state : Int32 = ages[toIndex(set_id)];
      var root_bit : Int32 = state % 2;
      var left_bit : Int32 = (state / 2) % 2;
      var right_bit : Int32 = state / 4;
      if (selected == 4) {
        misses := misses + 1;
        selected := left_bit;
        if (root_bit == 1) {
          selected := 2 + right_bit;
        };
        way := 4;
        while (way > 0) {
          way := way - 1;
          if (tags[toIndex(based + way)] < 0) {
            selected := way;
          };
        };
        line := based + selected;
        flushes := flushes + dirty[toIndex(line)];
        tags[toIndex(line)] := tag;
        dirty[toIndex(line)] := 0;
      };
      line := based + selected;
      if ((row + 3 * col + trace_id) % 13 < 4) {
        dirty[toIndex(line)] := 1;
      };
      if (selected < 2) {
        root_bit := 1;
        left_bit := 1 - selected;
      } else {
        root_bit := 0;
        right_bit := 3 - selected;
      };
      ages[toIndex(set_id)] := root_bit + 2 * left_bit + 4 * right_bit;
      if (request % 199 == 0) {
        digest := mix(digest, misses);
        digest := mix(digest, flushes);
      };
      request := request + 1;
    };
    digest := mix(digest, misses);
    digest := mix(digest, flushes);
    trace_id := trace_id + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
