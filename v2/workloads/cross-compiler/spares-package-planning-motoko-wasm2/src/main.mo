import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Finds minimum shipping cost across spare-part package types with stock limits and demand bands.
let optimal = Prim.Array_init<Int32>(769, 0);
let pending_cost = Prim.Array_init<Int32>(769, 0);
let picks = Prim.Array_init<Int32>(3845, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var center : Int32 = 0;
  while (center < 28) {
    var demand : Int32 = 0;
    while (demand <= 768) {
      optimal[toIndex(demand)] := 999999;
      demand := demand + 1;
    };
    optimal[toIndex(0)] := 0;
    var pack_kind : Int32 = 0;
    while (pack_kind < 5) {
      var units : Int32 = 11 + (pack_kind * 23 + center * 7) % 43;
      var postage : Int32 = units * (4 + pack_kind) + (center * 31 + pack_kind * 19) % 53;
      var stock : Int32 = 6 + (center * 17 + pack_kind * 23) % 12;
      demand := 0;
      while (demand <= 768) {
        var count : Int32 = 0;
        var balance : Int32 = demand;
        var best : Int32 = 999999;
        var best_count : Int32 = 0;
        while (balance >= 0 and count <= stock) {
          var proposed : Int32 = optimal[toIndex(balance)] + count * postage;
          if (proposed < best) {
            best := proposed;
            best_count := count;
          };
          balance := balance - units;
          count := count + 1;
        };
        pending_cost[toIndex(demand)] := best;
        picks[toIndex(pack_kind * 769 + demand)] := best_count;
        demand := demand + 1;
      };
      demand := 0;
      while (demand <= 768) {
        optimal[toIndex(demand)] := pending_cost[toIndex(demand)];
        demand := demand + 1;
      };
      pack_kind := pack_kind + 1;
    };
    var index : Int32 = 0;
    while (index < 80) {
      demand := 60 + (index * 17 + center * 13) % 654;
      var candidate : Int32 = demand;
      var chosen : Int32 = demand;
      var min_cost : Int32 = 999999;
      while (candidate <= demand + 24) {
        var fee : Int32 = optimal[toIndex(candidate)] + 13 * (candidate - demand);
        if (fee < min_cost) {
          min_cost := fee;
          chosen := candidate;
        };
        candidate := candidate + 1;
      };
      digest := mix(digest, min_cost);
      digest := mix(digest, chosen);
      if (min_cost < 999999) {
        pack_kind := 5;
        while (pack_kind > 0) {
          pack_kind := pack_kind - 1;
          var count : Int32 = picks[toIndex(pack_kind * 769 + chosen)];
          digest := mix(digest, count);
          var units : Int32 = 11 + (pack_kind * 23 + center * 7) % 43;
          chosen := chosen - count * units;
        };
      };
      index := index + 1;
    };
    center := center + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
