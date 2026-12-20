import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Resolves bounded municipal pipe throughput with residual augmenting paths and saturated outlet accounting.
let residual = Prim.Array_init<Int32>(2304, 0);
let queue = Prim.Array_init<Int32>(48, 0);
let parent_node = Prim.Array_init<Int32>(48, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var network : Int32 = 0;
  while (network < 25) {
    var i : Int32 = 0;
    while (i < 2304) {
      residual[toIndex(i)] := 0;
      i := i + 1;
    };
    var node_id : Int32 = 1;
    while (node_id < 47) {
      if (node_id < 13) {
        residual[toIndex(node_id)] := 6 + (node_id * 19 + network * 23) % 37;
      };
      if (node_id > 34) {
        residual[toIndex(node_id * 48 + 47)] := 9 + (node_id * 43 + network * 11) % 29;
      };
      var target : Int32 = node_id + 1;
      while (target < 47) {
        if ((node_id * 31 + target * 19 + network * 11) % 83 < 11 or target == node_id + 1) {
          residual[toIndex(node_id * 48 + target)] := 1 + (node_id * 13 + target * 29 + network * 37) % 24;
        };
        target := target + 1;
      };
      node_id := node_id + 1;
    };
    var total : Int32 = 0;
    var searching : Int32 = 1;
    while (searching > 0) {
      i := 0;
      while (i < 48) {
        parent_node[toIndex(i)] := -1;
        i := i + 1;
      };
      parent_node[toIndex(0)] := 0;
      queue[toIndex(0)] := 0;
      var read_index : Int32 = 0;
      var write_index : Int32 = 1;
      while (read_index < write_index and parent_node[toIndex(47)] < 0) {
        node_id := queue[toIndex(read_index)];
        var target : Int32 = 0;
        while (target < 48) {
          if (parent_node[toIndex(target)] < 0 and residual[toIndex(node_id * 48 + target)] > 0) {
            parent_node[toIndex(target)] := node_id;
            queue[toIndex(write_index)] := target;
            write_index := write_index + 1;
          };
          target := target + 1;
        };
        read_index := read_index + 1;
      };
      if (parent_node[toIndex(47)] < 0) {
        searching := 0;
      } else {
        var water : Int32 = 1000;
        node_id := 47;
        while (node_id > 0) {
          var from_id : Int32 = parent_node[toIndex(node_id)];
          var capacity : Int32 = residual[toIndex(from_id * 48 + node_id)];
          if (capacity < water) {
            water := capacity;
          };
          node_id := from_id;
        };
        node_id := 47;
        while (node_id > 0) {
          var from_id : Int32 = parent_node[toIndex(node_id)];
          var forward_index : Int32 = from_id * 48 + node_id;
          var reverse_index : Int32 = node_id * 48 + from_id;
          residual[toIndex(forward_index)] := residual[toIndex(forward_index)] - water;
          residual[toIndex(reverse_index)] := residual[toIndex(reverse_index)] + water;
          node_id := from_id;
        };
        total := total + water;
      };
    };
    digest := mix(digest, total);
    network := network + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
