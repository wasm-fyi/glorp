import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Builds a minimum-cost fiber network from bucketed survey links with path-compressed disjoint sets.
let head_weight = Prim.Array_init<Int32>(257, 0);
let next_edge = Prim.Array_init<Int32>(3073, 0);
let from_node = Prim.Array_init<Int32>(3073, 0);
let to_node = Prim.Array_init<Int32>(3073, 0);
let leader = Prim.Array_init<Int32>(512, 0);
let size_group = Prim.Array_init<Int32>(512, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var district : Int32 = 0;
  while (district < 24) {
    var weight : Int32 = 0;
    while (weight < 257) {
      head_weight[toIndex(weight)] := 0;
      weight := weight + 1;
    };
    var node_id : Int32 = 0;
    while (node_id < 512) {
      leader[toIndex(node_id)] := node_id;
      size_group[toIndex(node_id)] := 1;
      node_id := node_id + 1;
    };
    var edge : Int32 = 1;
    while (edge <= 3072) {
      var from_id : Int32 = (edge * 31 + (edge / 19) * 71 + district * 43) % 512;
      var to_id : Int32 = (from_id + 1 + (edge * 173 + district * 13) % 511) % 512;
      weight := 1 + (edge * 97 + (edge / 37) * 29 + district * 137) % 256;
      if (edge <= 512) {
        from_id := edge - 1;
        to_id := edge % 512;
      };
      from_node[toIndex(edge)] := from_id;
      to_node[toIndex(edge)] := to_id;
      next_edge[toIndex(edge)] := head_weight[toIndex(weight)];
      head_weight[toIndex(weight)] := edge;
      edge := edge + 1;
    };
    var connected : Int32 = 0;
    var total : Int32 = 0;
    weight := 1;
    while (weight < 257 and connected < 511) {
      edge := head_weight[toIndex(weight)];
      while (edge > 0 and connected < 511) {
        var a : Int32 = from_node[toIndex(edge)];
        var b : Int32 = to_node[toIndex(edge)];
        while (leader[toIndex(a)] != a) {
          var prior : Int32 = leader[toIndex(a)];
          leader[toIndex(a)] := leader[toIndex(prior)];
          a := leader[toIndex(a)];
        };
        while (leader[toIndex(b)] != b) {
          var prior : Int32 = leader[toIndex(b)];
          leader[toIndex(b)] := leader[toIndex(prior)];
          b := leader[toIndex(b)];
        };
        if (a != b) {
          if (size_group[toIndex(a)] < size_group[toIndex(b)]) {
            var swap : Int32 = a;
            a := b;
            b := swap;
          };
          leader[toIndex(b)] := a;
          size_group[toIndex(a)] := size_group[toIndex(a)] + size_group[toIndex(b)];
          connected := connected + 1;
          total := total + weight;
        };
        edge := next_edge[toIndex(edge)];
      };
      weight := weight + 1;
    };
    digest := mix(digest, total);
    digest := mix(digest, connected);
    district := district + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
