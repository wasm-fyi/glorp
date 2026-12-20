import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Indexes deterministic gateway prefix tables and resolves destination addresses to the longest installed prefix.
let branch_zero = Prim.Array_init<Int32>(8192, 0);
let branch_one = Prim.Array_init<Int32>(8192, 0);
let gateway = Prim.Array_init<Int32>(8192, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var zone : Int32 = 0;
  while (zone < 32) {
    var index : Int32 = 0;
    while (index < 8192) {
      branch_zero[toIndex(index)] := 0;
      branch_one[toIndex(index)] := 0;
      gateway[toIndex(index)] := 0;
      index := index + 1;
    };
    var next_node : Int32 = 2;
    var entry_id : Int32 = 0;
    while (entry_id < 432) {
      var address : Int32 = (entry_id * 9337 + (entry_id / 17) * 9871 + zone * 9677) % 65536;
      var length : Int32 = 3 + (entry_id * 37 + (entry_id / 23) * 19 + zone * 13) % 14;
      var cursor : Int32 = 1;
      var power : Int32 = 32768;
      var depth : Int32 = 0;
      while (depth < length) {
        var bit : Int32 = (address / power) % 2;
        var child : Int32 = branch_zero[toIndex(cursor)];
        if (bit == 1) {
          child := branch_one[toIndex(cursor)];
        };
        if (child == 0) {
          child := next_node;
          next_node := next_node + 1;
          if (bit == 0) {
            branch_zero[toIndex(cursor)] := child;
          } else {
            branch_one[toIndex(cursor)] := child;
          };
        };
        cursor := child;
        power := power / 2;
        depth := depth + 1;
      };
      gateway[toIndex(cursor)] := 1 + (entry_id * 113 + zone * 71) % 251;
      entry_id := entry_id + 1;
    };
    var query_id : Int32 = 0;
    while (query_id < 3072) {
      var address : Int32 = (query_id * 9311 + (query_id / 19) * 673 + zone * 397) % 65536;
      var depth : Int32 = 0;
      var cursor : Int32 = 1;
      var power : Int32 = 32768;
      var selected : Int32 = 0;
      var longest : Int32 = 0;
      while (cursor > 0 and depth < 16) {
        var bit : Int32 = (address / power) % 2;
        if (bit == 0) {
          cursor := branch_zero[toIndex(cursor)];
        } else {
          cursor := branch_one[toIndex(cursor)];
        };
        depth := depth + 1;
        if (cursor > 0) {
          if (gateway[toIndex(cursor)] > 0) {
            selected := gateway[toIndex(cursor)];
            longest := depth;
          };
        };
        power := power / 2;
      };
      digest := mix(digest, selected * 32 + longest);
      query_id := query_id + 1;
    };
    zone := zone + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
