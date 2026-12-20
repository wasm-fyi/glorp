import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Builds a suffix automaton for symbolized document blocks and checks streaming substring membership.
let trans = Prim.Array_init<Int32>(24576, 0);
let links = Prim.Array_init<Int32>(3072, 0);
let lengths = Prim.Array_init<Int32>(3072, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var document : Int32 = 0;
  while (document < 26) {
    var i : Int32 = 0;
    while (i < 24576) {
      trans[toIndex(i)] := 0;
      i := i + 1;
    };
    links[toIndex(1)] := 0;
    lengths[toIndex(1)] := 0;
    var used : Int32 = 2;
    var last : Int32 = 1;
    var pos : Int32 = 0;
    while (pos < 1440) {
      var symbol : Int32 = (pos * 31 + (pos / 13) * 19 + document * (pos % 37)) % 8;
      var fresh : Int32 = used;
      used := used + 1;
      lengths[toIndex(fresh)] := lengths[toIndex(last)] + 1;
      var cursor : Int32 = last;
      var updating : Int32 = 1;
      while (cursor > 0 and updating > 0) {
        var edge : Int32 = 8 * cursor + symbol;
        if (trans[toIndex(edge)] == 0) {
          trans[toIndex(edge)] := fresh;
          cursor := links[toIndex(cursor)];
        } else {
          updating := 0;
        };
      };
      if (cursor == 0) {
        links[toIndex(fresh)] := 1;
      } else {
        var target : Int32 = trans[toIndex(8 * cursor + symbol)];
        if (lengths[toIndex(cursor)] + 1 == lengths[toIndex(target)]) {
          links[toIndex(fresh)] := target;
        } else {
          var copy : Int32 = used;
          used := used + 1;
          lengths[toIndex(copy)] := lengths[toIndex(cursor)] + 1;
          links[toIndex(copy)] := links[toIndex(target)];
          i := 0;
          while (i < 8) {
            trans[toIndex(8 * copy + i)] := trans[toIndex(8 * target + i)];
            i := i + 1;
          };
          updating := 1;
          while (cursor > 0 and updating > 0) {
            var edge : Int32 = 8 * cursor + symbol;
            if (trans[toIndex(edge)] == target) {
              trans[toIndex(edge)] := copy;
              cursor := links[toIndex(cursor)];
            } else {
              updating := 0;
            };
          };
          links[toIndex(target)] := copy;
          links[toIndex(fresh)] := copy;
        };
      };
      last := fresh;
      pos := pos + 1;
    };
    var query_id : Int32 = 0;
    while (query_id < 512) {
      var origin : Int32 = (query_id * 71 + document * 29) % 1384;
      var size : Int32 = 3 + (query_id * 31 + document * 21) % 53;
      var state : Int32 = 1;
      var matched : Int32 = 0;
      while (matched < size and state > 0) {
        pos := origin + matched;
        var symbol : Int32 = (pos * 31 + (pos / 13) * 19 + document * (pos % 37)) % 8;
        if (query_id % 3 == 0 and matched == size / 2) {
          symbol := (symbol + 3) % 8;
        };
        state := trans[toIndex(8 * state + symbol)];
        if (state > 0) {
          matched := matched + 1;
        };
      };
      digest := mix(digest, matched);
      query_id := query_id + 1;
    };
    document := document + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
