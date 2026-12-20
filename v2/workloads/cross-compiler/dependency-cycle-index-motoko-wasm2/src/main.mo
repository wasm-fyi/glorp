import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Finds strongly connected package dependency groups using iterative post-order traversal and a compressed transpose.
let inputs = Prim.Array_init<Int32>(2048, 0);
let rev_start = Prim.Array_init<Int32>(513, 0);
let reverse_next = Prim.Array_init<Int32>(513, 0);
let reverse_edge = Prim.Array_init<Int32>(2048, 0);
let visited = Prim.Array_init<Int32>(512, 0);
let component_label = Prim.Array_init<Int32>(512, 0);
let vertex_stack = Prim.Array_init<Int32>(512, 0);
let edge_stack = Prim.Array_init<Int32>(512, 0);
let finish_order = Prim.Array_init<Int32>(512, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var repository : Int32 = 0;
  while (repository < 24) {
    var vertex : Int32 = 0;
    while (vertex <= 512) {
      rev_start[toIndex(vertex)] := 0;
      vertex := vertex + 1;
    };
    vertex := 0;
    while (vertex < 512) {
      visited[toIndex(vertex)] := 0;
      component_label[toIndex(vertex)] := 0;
      var j : Int32 = 0;
      while (j < 4) {
        var target : Int32 = (vertex / 32) * 32 + (vertex * (j + 3) + j * 17 + repository * 11) % 32;
        if (j == 3 and vertex < 480 and (vertex + repository) % 19 == 0) {
          target := target + 32;
        };
        inputs[toIndex(vertex * 4 + j)] := target;
        rev_start[toIndex(target + 1)] := rev_start[toIndex(target + 1)] + 1;
        j := j + 1;
      };
      vertex := vertex + 1;
    };
    vertex := 0;
    while (vertex < 512) {
      rev_start[toIndex(vertex + 1)] := rev_start[toIndex(vertex + 1)] + rev_start[toIndex(vertex)];
      reverse_next[toIndex(vertex)] := rev_start[toIndex(vertex)];
      vertex := vertex + 1;
    };
    var edge : Int32 = 0;
    while (edge < 2048) {
      var target : Int32 = inputs[toIndex(edge)];
      var slot : Int32 = reverse_next[toIndex(target)];
      reverse_edge[toIndex(slot)] := edge / 4;
      reverse_next[toIndex(target)] := slot + 1;
      edge := edge + 1;
    };
    var finished : Int32 = 0;
    var root : Int32 = 0;
    while (root < 512) {
      if (visited[toIndex(root)] == 0) {
        visited[toIndex(root)] := 1;
        vertex_stack[toIndex(0)] := root;
        edge_stack[toIndex(0)] := 0;
        var depth : Int32 = 1;
        while (depth > 0) {
          vertex := vertex_stack[toIndex(depth - 1)];
          var probe : Int32 = edge_stack[toIndex(depth - 1)];
          if (probe == 4) {
            finish_order[toIndex(finished)] := vertex;
            finished := finished + 1;
            depth := depth - 1;
          } else {
            edge_stack[toIndex(depth - 1)] := probe + 1;
            var target : Int32 = inputs[toIndex(vertex * 4 + probe)];
            if (visited[toIndex(target)] == 0) {
              visited[toIndex(target)] := 1;
              vertex_stack[toIndex(depth)] := target;
              edge_stack[toIndex(depth)] := 0;
              depth := depth + 1;
            };
          };
        };
      };
      root := root + 1;
    };
    var group : Int32 = 1;
    while (finished > 0) {
      finished := finished - 1;
      root := finish_order[toIndex(finished)];
      if (component_label[toIndex(root)] == 0) {
        component_label[toIndex(root)] := group;
        vertex_stack[toIndex(0)] := root;
        var depth : Int32 = 1;
        var size : Int32 = 0;
        var smallest : Int32 = root;
        while (depth > 0) {
          depth := depth - 1;
          vertex := vertex_stack[toIndex(depth)];
          size := size + 1;
          if (vertex < smallest) {
            smallest := vertex;
          };
          edge := rev_start[toIndex(vertex)];
          var limit : Int32 = rev_start[toIndex(vertex + 1)];
          while (edge < limit) {
            var target : Int32 = reverse_edge[toIndex(edge)];
            if (component_label[toIndex(target)] == 0) {
              component_label[toIndex(target)] := group;
              vertex_stack[toIndex(depth)] := target;
              depth := depth + 1;
            };
            edge := edge + 1;
          };
        };
        component_label[toIndex(smallest)] := 512 + size * 1024;
        group := group + 1;
      };
    };
    vertex := 0;
    while (vertex < 512) {
      if (component_label[toIndex(vertex)] > 512) {
        var encoded : Int32 = component_label[toIndex(vertex)];
        digest := mix(digest, vertex);
        digest := mix(digest, encoded / 1024);
      };
      vertex := vertex + 1;
    };
    repository := repository + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
