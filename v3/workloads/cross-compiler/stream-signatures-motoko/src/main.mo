import Prim "mo:⛔";

func toIndex(n : Int) : Nat { assert n >= 0; Prim.abs(n) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int, value : Int) : Int {
  return (digest * 31 + value) % 16777213;
};

// Aho-Corasick matching over symbol streams with inherited suffix matches.
let edge = Prim.Array_init<Int>(16384, 0);
let fail = Prim.Array_init<Int>(1024, 0);
let output = Prim.Array_init<Int>(1024, 0);
let queue = Prim.Array_init<Int>(1024, 0);
func symbol(word : Int, offset : Int, dictionary : Int) : Int {
  return ((word / (offset + 1)) * 37 + (word % (offset + 3)) * 53 + offset * dictionary) % 16;
};
func benchmark() : Int {
  var digest : Int = 17;
  var dictionary : Int = 0;
  while (dictionary < 16) {
    var i : Int = 0;
    while (i < 16384) {
      edge[toIndex(i)] := 0;
      i := i + 1;
    };
    i := 0;
    while (i < 1024) {
      fail[toIndex(i)] := 0;
      output[toIndex(i)] := 0;
      i := i + 1;
    };
    var nodes : Int = 1;
    var word : Int = 0;
    while (word < 96) {
      var length : Int = 2 + (word + dictionary) % 8;
      var pos : Int = 0;
      var state : Int = 0;
      while (pos < length) {
        var key : Int = state * 16 + symbol(word, pos, dictionary);
        if (edge[toIndex(key)] == 0) {
          edge[toIndex(key)] := nodes;
          nodes := nodes + 1;
        };
        state := edge[toIndex(key)];
        pos := pos + 1;
      };
      output[toIndex(state)] := output[toIndex(state)] + word + 1;
      word := word + 1;
    };
    var read : Int = 0;
    var written : Int = 0;
    i := 0;
    while (i < 16) {
      if (edge[toIndex(i)] != 0) {
        queue[toIndex(written)] := edge[toIndex(i)];
        written := written + 1;
      };
      i := i + 1;
    };
    while (read < written) {
      var node : Int = queue[toIndex(read)];
      read := read + 1;
      i := 0;
      while (i < 16) {
        var slot : Int = node * 16 + i;
        var next : Int = edge[toIndex(slot)];
        var fallback : Int = edge[toIndex(fail[toIndex(node)] * 16 + i)];
        if (next == 0) {
          edge[toIndex(slot)] := fallback;
        } else {
          fail[toIndex(next)] := fallback;
          output[toIndex(next)] := output[toIndex(next)] + output[toIndex(fallback)];
          queue[toIndex(written)] := next;
          written := written + 1;
        };
        i := i + 1;
      };
    };
    var state : Int = 0;
    i := 0;
    while (i < 16384) {
      var slot : Int = i % 29;
      var word : Int = (i / 29 * 37 + dictionary * 13) % 96;
      var ch : Int = ((i * 893 + (i / 7) * 71) / 13) % 16;
      if (slot < 2 + (word + dictionary) % 8) {
        ch := symbol(word, slot, dictionary);
      };
      state := edge[toIndex(state * 16 + ch)];
      digest := mix(digest, output[toIndex(state)]);
      i := i + 1;
    };
    dictionary := dictionary + 1;
  };
  return digest;
};
Prim.debugPrint(debug_show Prim.abs(benchmark()));
