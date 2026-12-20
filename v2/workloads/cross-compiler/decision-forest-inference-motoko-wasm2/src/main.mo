import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Executes a fixed-point decision forest over equipment readings with missing-value routing and class aggregation.
let feature_id = Prim.Array_init<Int32>(744, 0);
let thresholds = Prim.Array_init<Int32>(744, 0);
let missing_direction = Prim.Array_init<Int32>(744, 0);
let leaf_class = Prim.Array_init<Int32>(768, 0);
let sensors = Prim.Array_init<Int32>(16, 0);
let scores = Prim.Array_init<Int32>(8, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var scenario : Int32 = 0;
  while (scenario < 22) {
    var tree : Int32 = 0;
    while (tree < 24) {
      var node_id : Int32 = 0;
      while (node_id < 31) {
        var index : Int32 = tree * 31 + node_id;
        feature_id[toIndex(index)] := (tree * 19 + node_id * 31 + scenario * 13) % 16;
        thresholds[toIndex(index)] := 80 + (index * 97 + scenario * 83 + (index / 17) * 31) % 364;
        missing_direction[toIndex(index)] := (tree * 71 + node_id * 59 + scenario * 43) % 2;
        node_id := node_id + 1;
      };
      var leaf : Int32 = 0;
      while (leaf < 32) {
        var index : Int32 = tree * 32 + leaf;
        leaf_class[toIndex(index)] := (index * 13 + (index / 19) * 17 + scenario * 19) % 8;
        leaf := leaf + 1;
      };
      tree := tree + 1;
    };
    var observation : Int32 = 0;
    while (observation < 1024) {
      var field : Int32 = 0;
      while (field < 16) {
        sensors[toIndex(field)] := (observation * (13 + field * 17) + scenario * 31 + (observation / 23) * 19) % 512;
        if ((observation * 31 + field * 37 + scenario * 23) % 43 < 8) {
          sensors[toIndex(field)] := -1;
        };
        field := field + 1;
      };
      var class_id : Int32 = 0;
      while (class_id < 8) {
        scores[toIndex(class_id)] := 0;
        class_id := class_id + 1;
      };
      tree := 0;
      while (tree < 24) {
        var node_id : Int32 = 0;
        while (node_id < 31) {
          var index : Int32 = tree * 31 + node_id;
          field := feature_id[toIndex(index)];
          var value : Int32 = sensors[toIndex(field)];
          var direction : Int32 = missing_direction[toIndex(index)];
          if (value >= 0) {
            direction := 0;
            if (value > thresholds[toIndex(index)]) {
              direction := 1;
            };
          };
          node_id := 2 * node_id + direction + 1;
        };
        class_id := leaf_class[toIndex(tree * 32 + node_id - 31)];
        scores[toIndex(class_id)] := scores[toIndex(class_id)] + 1 + tree % 4;
        tree := tree + 1;
      };
      var predicted : Int32 = 0;
      class_id := 1;
      while (class_id < 8) {
        if (scores[toIndex(class_id)] > scores[toIndex(predicted)]) {
          predicted := class_id;
        };
        class_id := class_id + 1;
      };
      digest := mix(digest, predicted * 128 + scores[toIndex(predicted)]);
      observation := observation + 1;
    };
    scenario := scenario + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
