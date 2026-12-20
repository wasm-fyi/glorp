import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Reorders sparse mesh rows with degree-sorted breadth-first passes and measures the resulting matrix bandwidth.
let head_edge = Prim.Array_init<Int32>(384, 0);
let edge_next = Prim.Array_init<Int32>(3072, 0);
let target_node = Prim.Array_init<Int32>(3072, 0);
let degrees = Prim.Array_init<Int32>(384, 0);
let order_id = Prim.Array_init<Int32>(384, 0);
let queue = Prim.Array_init<Int32>(384, 0);
let candidates = Prim.Array_init<Int32>(384, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var mesh_case : Int32 = 0;
  while (mesh_case < 24) {
    var vertex : Int32 = 0;
    while (vertex < 384) {
      head_edge[toIndex(vertex)] := 0;
      degrees[toIndex(vertex)] := 0;
      order_id[toIndex(vertex)] := -1;
      vertex := vertex + 1;
    };
    var edge : Int32 = 0;
    vertex := 0;
    while (vertex < 384) {
      var side_no : Int32 = 0;
      while (side_no < 3) {
        var destination : Int32 = (vertex + 1 + (vertex * (side_no + 7) + mesh_case * 13 + side_no * 17) % 79) % 384;
        if (side_no == 0) {
          destination := (vertex + 1) % 384;
        };
        target_node[toIndex(edge)] := destination;
        edge_next[toIndex(edge)] := head_edge[toIndex(vertex)];
        head_edge[toIndex(vertex)] := edge + 1;
        target_node[toIndex(edge + 1)] := vertex;
        edge_next[toIndex(edge + 1)] := head_edge[toIndex(destination)];
        head_edge[toIndex(destination)] := edge + 2;
        degrees[toIndex(vertex)] := degrees[toIndex(vertex)] + 1;
        degrees[toIndex(destination)] := degrees[toIndex(destination)] + 1;
        edge := edge + 2;
        side_no := side_no + 1;
      };
      vertex := vertex + 1;
    };
    var root : Int32 = 0;
    vertex := 1;
    while (vertex < 384) {
      if (degrees[toIndex(vertex)] < degrees[toIndex(root)]) {
        root := vertex;
      };
      vertex := vertex + 1;
    };
    var read_index : Int32 = 0;
    var write_index : Int32 = 1;
    order_id[toIndex(root)] := 0;
    queue[toIndex(0)] := root;
    while (read_index < write_index) {
      vertex := queue[toIndex(read_index)];
      edge := head_edge[toIndex(vertex)];
      var candidate_count : Int32 = 0;
      while (edge > 0) {
        var neighbor : Int32 = target_node[toIndex(edge - 1)];
        if (order_id[toIndex(neighbor)] < 0) {
          order_id[toIndex(neighbor)] := 0;
          var position : Int32 = candidate_count;
          var key : Int32 = degrees[toIndex(neighbor)] * 384 + neighbor;
          var sorting : Int32 = 1;
          while (position > 0 and sorting > 0) {
            var previous_id : Int32 = candidates[toIndex(position - 1)];
            if (degrees[toIndex(previous_id)] * 384 + previous_id > key) {
              candidates[toIndex(position)] := previous_id;
              position := position - 1;
            } else {
              sorting := 0;
            };
          };
          candidates[toIndex(position)] := neighbor;
          candidate_count := candidate_count + 1;
        };
        edge := edge_next[toIndex(edge - 1)];
      };
      var i : Int32 = 0;
      while (i < candidate_count) {
        var neighbor : Int32 = candidates[toIndex(i)];
        order_id[toIndex(neighbor)] := write_index;
        queue[toIndex(write_index)] := neighbor;
        write_index := write_index + 1;
        i := i + 1;
      };
      read_index := read_index + 1;
    };
    var prior_width : Int32 = 0;
    var reordered_width : Int32 = 0;
    var distance_sum : Int32 = 0;
    vertex := 0;
    while (vertex < 384) {
      edge := head_edge[toIndex(vertex)];
      while (edge > 0) {
        var neighbor : Int32 = target_node[toIndex(edge - 1)];
        var old_delta : Int32 = vertex - neighbor;
        var new_delta : Int32 = order_id[toIndex(vertex)] - order_id[toIndex(neighbor)];
        if (old_delta < 0) {
          old_delta := 0 - old_delta;
        };
        if (new_delta < 0) {
          new_delta := 0 - new_delta;
        };
        if (old_delta > prior_width) {
          prior_width := old_delta;
        };
        if (new_delta > reordered_width) {
          reordered_width := new_delta;
        };
        distance_sum := distance_sum + new_delta;
        edge := edge_next[toIndex(edge - 1)];
      };
      vertex := vertex + 1;
    };
    digest := mix(digest, prior_width);
    digest := mix(digest, reordered_width);
    digest := mix(digest, distance_sum);
    mesh_case := mesh_case + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
