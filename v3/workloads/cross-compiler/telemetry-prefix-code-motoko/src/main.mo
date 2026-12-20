import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Builds a deterministic Huffman tree for telemetry symbols and traverses its emitted prefix codes.
let weights = Prim.Array_init<Int32>(128, 0);
let parent_node = Prim.Array_init<Int32>(128, 0);
let left_child = Prim.Array_init<Int32>(128, 0);
let right_child = Prim.Array_init<Int32>(128, 0);
let active = Prim.Array_init<Int32>(128, 0);
let path_bits = Prim.Array_init<Int32>(64, 0);
let symbols = Prim.Array_init<Int32>(1024, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var segment : Int32 = 0;
  while (segment < 30) {
    var i : Int32 = 0;
    while (i < 128) {
      active[toIndex(i)] := 0;
      weights[toIndex(i)] := 0;
      parent_node[toIndex(i)] := 0;
      i := i + 1;
    };
    i := 0;
    while (i < 1024) {
      var symbol : Int32 = (i * 71 + segment * 17 + (i / 19) * 13) % 64;
      if (i % 7 < 4) {
        symbol := (i * 3 + segment * 11 + (i / 13) * 17) % 19;
      };
      symbols[toIndex(i)] := symbol;
      weights[toIndex(symbol)] := weights[toIndex(symbol)] + 1;
      active[toIndex(symbol)] := 1;
      i := i + 1;
    };
    var used : Int32 = 64;
    var creating : Int32 = 1;
    var root : Int32 = 0;
    while (creating > 0) {
      var first : Int32 = 128;
      var second : Int32 = 128;
      var first_cost : Int32 = 2048;
      var second_cost : Int32 = 2048;
      i := 0;
      while (i < used) {
        if (active[toIndex(i)] == 1) {
          var cost : Int32 = weights[toIndex(i)];
          if (cost < first_cost) {
            second_cost := first_cost;
            second := first;
            first_cost := cost;
            first := i;
          } else if (cost < second_cost) {
            second_cost := cost;
            second := i;
          };
        };
        i := i + 1;
      };
      if (second == 128) {
        creating := 0;
        root := first;
      } else {
        weights[toIndex(used)] := first_cost + second_cost;
        parent_node[toIndex(first)] := used;
        parent_node[toIndex(second)] := used;
        left_child[toIndex(used)] := first;
        right_child[toIndex(used)] := second;
        active[toIndex(first)] := 0;
        active[toIndex(second)] := 0;
        active[toIndex(used)] := 1;
        used := used + 1;
      };
    };
    var bit_count : Int32 = 0;
    i := 0;
    while (i < 1024) {
      var symbol : Int32 = symbols[toIndex(i)];
      var depth : Int32 = 0;
      var node_id : Int32 = symbol;
      while (node_id != root) {
        var parent : Int32 = parent_node[toIndex(node_id)];
        var branch : Int32 = 0;
        if (right_child[toIndex(parent)] == node_id) {
          branch := 1;
        };
        path_bits[toIndex(depth)] := branch;
        depth := depth + 1;
        node_id := parent;
      };
      bit_count := bit_count + depth;
      node_id := root;
      while (depth > 0) {
        depth := depth - 1;
        if (path_bits[toIndex(depth)] == 0) {
          node_id := left_child[toIndex(node_id)];
        } else {
          node_id := right_child[toIndex(node_id)];
        };
      };
      digest := mix(digest, node_id);
      i := i + 1;
    };
    digest := mix(digest, bit_count);
    segment := segment + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
