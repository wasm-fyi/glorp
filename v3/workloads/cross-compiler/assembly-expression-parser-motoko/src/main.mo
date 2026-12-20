import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Parses nested assembly expressions into checked material costs, leaf counts and component depth.
let token_stream = Prim.Array_init<Int32>(8192, 0);
let costs = Prim.Array_init<Int32>(128, 0);
let leaves = Prim.Array_init<Int32>(128, 0);
let multiplier = Prim.Array_init<Int32>(128, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var plant : Int32 = 0;
  while (plant < 30) {
    var used : Int32 = 0;
    var batch : Int32 = 0;
    while (batch < 128) {
      var layers : Int32 = 1 + (batch * 37 + plant * 13) % 9;
      var level : Int32 = 0;
      while (level < layers) {
        var count : Int32 = 1 + (batch * 7 + level * 17 + plant * 13) % 3;
        token_stream[toIndex(used)] := 1000 + count;
        token_stream[toIndex(used + 1)] := 13 + (batch * 19 + level * 31 + plant * 43) % 113;
        used := used + 2;
        level := level + 1;
      };
      level := layers;
      while (level > 0) {
        level := level - 1;
        token_stream[toIndex(used)] := 21 + (batch * 17 + level * 13 + plant * 37) % 107;
        token_stream[toIndex(used + 1)] := 0;
        used := used + 2;
      };
      batch := batch + 1;
    };
    var pos : Int32 = 0;
    var depth : Int32 = 0;
    var most_nested : Int32 = 0;
    var total_cost : Int32 = 0;
    var total_leaves : Int32 = 0;
    while (pos < used) {
      var token : Int32 = token_stream[toIndex(pos)];
      if (token >= 1000) {
        costs[toIndex(depth)] := 0;
        leaves[toIndex(depth)] := 0;
        multiplier[toIndex(depth)] := token - 1000;
        depth := depth + 1;
        if (depth > most_nested) {
          most_nested := depth;
        };
      } else if (token == 0) {
        depth := depth - 1;
        var product : Int32 = costs[toIndex(depth)] * multiplier[toIndex(depth)];
        var count : Int32 = leaves[toIndex(depth)] * multiplier[toIndex(depth)];
        if (depth == 0) {
          total_cost := total_cost + product;
          total_leaves := total_leaves + count;
          digest := mix(digest, product);
          digest := mix(digest, count);
        } else {
          costs[toIndex(depth - 1)] := costs[toIndex(depth - 1)] + product;
          leaves[toIndex(depth - 1)] := leaves[toIndex(depth - 1)] + count;
        };
      } else {
        costs[toIndex(depth - 1)] := costs[toIndex(depth - 1)] + token;
        leaves[toIndex(depth - 1)] := leaves[toIndex(depth - 1)] + 1;
      };
      pos := pos + 1;
    };
    digest := mix(digest, total_cost % 16777213);
    digest := mix(digest, total_leaves);
    digest := mix(digest, most_nested);
    plant := plant + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
