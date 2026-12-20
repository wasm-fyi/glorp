import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Propagates ternary test patterns across combinational netlists and records changed outputs at successive vectors.
let node_a = Prim.Array_init<Int32>(768, 0);
let node_b = Prim.Array_init<Int32>(768, 0);
let gate_kind = Prim.Array_init<Int32>(768, 0);
let levels = Prim.Array_init<Int32>(768, 0);
let previous = Prim.Array_init<Int32>(768, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var board : Int32 = 0;
  while (board < 24) {
    var node_id : Int32 = 0;
    while (node_id < 768) {
      previous[toIndex(node_id)] := 2;
      if (node_id >= 32) {
        node_a[toIndex(node_id)] := (node_id * 17 + (node_id / 31) * 73 + board * 19) % node_id;
        node_b[toIndex(node_id)] := (node_id * 71 + (node_id / 17) * 31 + board * 43) % node_id;
        gate_kind[toIndex(node_id)] := (node_id * 17 + board * 13) % 5;
      };
      node_id := node_id + 1;
    };
    var pattern : Int32 = 0;
    while (pattern < 96) {
      node_id := 0;
      while (node_id < 32) {
        var seed : Int32 = (node_id * 13 + pattern * (31 + node_id % 7) + board * 19) % 43;
        levels[toIndex(node_id)] := seed % 2;
        if (seed < 7) {
          levels[toIndex(node_id)] := 2;
        };
        node_id := node_id + 1;
      };
      while (node_id < 768) {
        var i : Int32 = node_a[toIndex(node_id)];
        var j : Int32 = node_b[toIndex(node_id)];
        var a : Int32 = levels[toIndex(i)];
        var b : Int32 = levels[toIndex(j)];
        var op : Int32 = gate_kind[toIndex(node_id)];
        var value : Int32 = 2;
        if (op == 0) {
          if (a == 0 or b == 0) {
            value := 0;
          } else if (a == 1 and b == 1) {
            value := 1;
          };
        } else if (op == 1) {
          if (a == 1 or b == 1) {
            value := 1;
          } else if (a == 0 and b == 0) {
            value := 0;
          };
        } else if (op == 2) {
          if (a < 2 and b < 2) {
            value := (a + b) % 2;
          };
        } else if (op == 3) {
          if (a < 2) {
            value := 1 - a;
          };
        } else {
          if (a == b) {
            value := a;
          };
        };
        levels[toIndex(node_id)] := value;
        if (node_id >= 704 and value != previous[toIndex(node_id)]) {
          digest := mix(digest, node_id * 3 + value);
        };
        previous[toIndex(node_id)] := value;
        node_id := node_id + 1;
      };
      digest := mix(digest, pattern);
      pattern := pattern + 1;
    };
    board := board + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
