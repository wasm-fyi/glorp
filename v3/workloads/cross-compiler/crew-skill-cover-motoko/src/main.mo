import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Finds minimum-cost maintenance crews for required skill masks using snapshot dynamic programming.
let optimal = Prim.Array_init<Int32>(512, 0);
let next_cost = Prim.Array_init<Int32>(512, 0);
let merged_map = Prim.Array_init<Int32>(512, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var project : Int32 = 0;
  while (project < 48) {
    var subset : Int32 = 0;
    while (subset < 512) {
      optimal[toIndex(subset)] := 20000;
      subset := subset + 1;
    };
    optimal[toIndex(0)] := 0;
    var worker : Int32 = 0;
    while (worker < 57) {
      var skills : Int32 = (worker * 53 + project * 31 + (worker / 11) * 173) % 512;
      var charge : Int32 = 31 + (worker * 71 + project * 13 + (worker / 5) * 19) % 877;
      subset := 0;
      while (subset < 512) {
        next_cost[toIndex(subset)] := optimal[toIndex(subset)];
        subset := subset + 1;
      };
      merged_map[toIndex(0)] := skills;
      var stride : Int32 = 1;
      while (stride < 512) {
        var added : Int32 = 0;
        if ((skills / stride) % 2 == 0) {
          added := stride;
        };
        subset := 0;
        while (subset < stride) {
          merged_map[toIndex(subset + stride)] := merged_map[toIndex(subset)] + added;
          subset := subset + 1;
        };
        stride := stride * 2;
      };
      subset := 0;
      while (subset < 512) {
        var merged : Int32 = merged_map[toIndex(subset)];
        var quote : Int32 = optimal[toIndex(subset)] + charge;
        if (quote < next_cost[toIndex(merged)]) {
          next_cost[toIndex(merged)] := quote;
        };
        subset := subset + 1;
      };
      subset := 0;
      while (subset < 512) {
        optimal[toIndex(subset)] := next_cost[toIndex(subset)];
        subset := subset + 1;
      };
      worker := worker + 1;
    };
    var bit : Int32 = 1;
    while (bit < 512) {
      subset := 0;
      while (subset < 512) {
        if ((subset / bit) % 2 == 0) {
          var bigger : Int32 = subset + bit;
          if (optimal[toIndex(bigger)] < optimal[toIndex(subset)]) {
            optimal[toIndex(subset)] := optimal[toIndex(bigger)];
          };
        };
        subset := subset + 1;
      };
      bit := bit * 2;
    };
    subset := 0;
    while (subset < 512) {
      digest := mix(digest, optimal[toIndex(subset)]);
      subset := subset + 1;
    };
    project := project + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
