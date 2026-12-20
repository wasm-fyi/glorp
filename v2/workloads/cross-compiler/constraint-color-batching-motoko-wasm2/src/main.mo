import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Schedules conflicting simulation constraints into independent update batches using greedy incidence coloring.
let incident = Prim.Array_init<Int32>(1536, 0);
let incidence_next = Prim.Array_init<Int32>(3072, 0);
let incidence_item = Prim.Array_init<Int32>(3072, 0);
let forbidden = Prim.Array_init<Int32>(128, 0);
let batch_color = Prim.Array_init<Int32>(1536, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var scene : Int32 = 0;
  while (scene < 32) {
    var node_id : Int32 = 0;
    while (node_id < 1536) {
      incident[toIndex(node_id)] := 0;
      node_id := node_id + 1;
    };
    var color : Int32 = 0;
    while (color < 128) {
      forbidden[toIndex(color)] := 0;
      color := color + 1;
    };
    var edge : Int32 = 0;
    while (edge < 1536) {
      var first : Int32 = (edge * 71 + (edge / 11) * 47 + scene * 29) % 1536;
      var second : Int32 = (first + 1 + (edge * 31 + scene * 17) % 53) % 1536;
      var side_id : Int32 = 0;
      while (side_id < 2) {
        node_id := first;
        if (side_id == 1) {
          node_id := second;
        };
        var item : Int32 = incident[toIndex(node_id)];
        while (item > 0) {
          var prev : Int32 = incidence_item[toIndex(item - 1)];
          color := batch_color[toIndex(prev)];
          forbidden[toIndex(color)] := edge + 1;
          item := incidence_next[toIndex(item - 1)];
        };
        side_id := side_id + 1;
      };
      color := 0;
      while (forbidden[toIndex(color)] == edge + 1) {
        color := color + 1;
      };
      batch_color[toIndex(edge)] := color;
      var base : Int32 = 2 * edge;
      incidence_item[toIndex(base)] := edge;
      incidence_item[toIndex(base + 1)] := edge;
      incidence_next[toIndex(base)] := incident[toIndex(first)];
      incidence_next[toIndex(base + 1)] := incident[toIndex(second)];
      incident[toIndex(first)] := base + 1;
      incident[toIndex(second)] := base + 2;
      digest := mix(digest, color);
      edge := edge + 1;
    };
    scene := scene + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
