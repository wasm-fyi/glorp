import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Builds a static bounding-volume tree and enumerates candidate occluders for fixed-point visibility rays.
let min_x = Prim.Array_init<Int32>(512, 0);
let max_x = Prim.Array_init<Int32>(512, 0);
let min_y = Prim.Array_init<Int32>(512, 0);
let max_y = Prim.Array_init<Int32>(512, 0);
let pending = Prim.Array_init<Int32>(512, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var scene : Int32 = 0;
  while (scene < 26) {
    var item : Int32 = 0;
    while (item < 256) {
      var sector_x : Int32 = (item / 16) % 4;
      var sector_y : Int32 = (item / 64) % 4;
      var x : Int32 = sector_x * 128 + (item * 97 + scene * 71) % 113;
      var y : Int32 = sector_y * 128 + (item * 71 + scene * 97) % 113;
      min_x[toIndex(256 + item)] := x;
      min_y[toIndex(256 + item)] := y;
      max_x[toIndex(256 + item)] := x + 4 + (item * 43 + scene * 17) % 29;
      max_y[toIndex(256 + item)] := y + 4 + (item * 37 + scene * 23) % 25;
      item := item + 1;
    };
    var node_id : Int32 = 255;
    while (node_id > 0) {
      var left : Int32 = 2 * node_id;
      var right : Int32 = left + 1;
      min_x[toIndex(node_id)] := min_x[toIndex(left)];
      min_y[toIndex(node_id)] := min_y[toIndex(left)];
      max_x[toIndex(node_id)] := max_x[toIndex(left)];
      max_y[toIndex(node_id)] := max_y[toIndex(left)];
      if (min_x[toIndex(right)] < min_x[toIndex(node_id)]) {
        min_x[toIndex(node_id)] := min_x[toIndex(right)];
      };
      if (min_y[toIndex(right)] < min_y[toIndex(node_id)]) {
        min_y[toIndex(node_id)] := min_y[toIndex(right)];
      };
      if (max_x[toIndex(right)] > max_x[toIndex(node_id)]) {
        max_x[toIndex(node_id)] := max_x[toIndex(right)];
      };
      if (max_y[toIndex(right)] > max_y[toIndex(node_id)]) {
        max_y[toIndex(node_id)] := max_y[toIndex(right)];
      };
      node_id := node_id - 1;
    };
    var ray_id : Int32 = 0;
    while (ray_id < 320) {
      var x : Int32 = (ray_id * 29 + scene * 47) % 99;
      var y : Int32 = (ray_id * 31 + scene * 67 + (ray_id / 17) * 13) % 512;
      var slope : Int32 = (ray_id * 53 + scene * 23) % 145 - 72;
      var hits : Int32 = 0;
      var hit_ids : Int32 = 0;
      pending[toIndex(0)] := 1;
      var depth : Int32 = 1;
      while (depth > 0) {
        depth := depth - 1;
        node_id := pending[toIndex(depth)];
        var start_x : Int32 = min_x[toIndex(node_id)];
        var stop_x : Int32 = max_x[toIndex(node_id)];
        if (x > start_x) {
          start_x := x;
        };
        if (start_x <= stop_x) {
          var at_start : Int32 = 64 * y + slope * (start_x - x);
          var at_stop : Int32 = 64 * y + slope * (stop_x - x);
          var bottom : Int32 = at_start;
          var top : Int32 = at_stop;
          if (at_start > at_stop) {
            bottom := at_stop;
            top := at_start;
          };
          if (top >= 64 * min_y[toIndex(node_id)] and bottom <= 64 * max_y[toIndex(node_id)]) {
            if (node_id >= 256) {
              hits := hits + 1;
              hit_ids := hit_ids + node_id - 255;
            } else {
              pending[toIndex(depth)] := 2 * node_id + 1;
              pending[toIndex(depth + 1)] := 2 * node_id;
              depth := depth + 2;
            };
          };
        };
      };
      digest := mix(digest, hits);
      digest := mix(digest, hit_ids);
      ray_id := ray_id + 1;
    };
    scene := scene + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
