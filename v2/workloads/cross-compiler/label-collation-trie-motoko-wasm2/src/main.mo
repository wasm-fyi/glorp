import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Builds a counted radix trie for inventory label collation and answers observed-prefix queries.
let children = Prim.Array_init<Int32>(131072, 0);
let counts = Prim.Array_init<Int32>(8192, 0);
let letters = Prim.Array_init<Int32>(15, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var depot : Int32 = 0;
  while (depot < 12) {
    var pos : Int32 = 0;
    while (pos < 131072) {
      children[toIndex(pos)] := 0;
      pos := pos + 1;
    };
    var item : Int32 = 0;
    var next_node : Int32 = 1;
    while (item < 512) {
      var length : Int32 = 5 + (item * 17 + depot) % 8;
      pos := 0;
      while (pos < length) {
        var symbol : Int32 = ((item / 11) * (pos + 7) * 13 + item * (19 + pos) + depot * 5) % 16;
        if (pos < 3) {
          symbol := ((item / 19) * (pos + 7) + depot * 3) % 16;
        };
        letters[toIndex(pos)] := symbol;
        pos := pos + 1;
      };
      var node_id : Int32 = 0;
      pos := 0;
      while (pos < length) {
        var edge : Int32 = node_id * 16 + letters[toIndex(pos)];
        var child : Int32 = children[toIndex(edge)];
        if (child == 0) {
          child := next_node;
          next_node := next_node + 1;
          children[toIndex(edge)] := child;
          counts[toIndex(child)] := 0;
        };
        counts[toIndex(child)] := counts[toIndex(child)] + 1;
        node_id := child;
        pos := pos + 1;
      };
      node_id := 0;
      pos := 0;
      while (pos < length - 2) {
        node_id := children[toIndex(node_id * 16 + letters[toIndex(pos)])];
        digest := mix(digest, counts[toIndex(node_id)]);
        pos := pos + 1;
      };
      item := item + 1;
    };
    digest := mix(digest, next_node);
    depot := depot + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
