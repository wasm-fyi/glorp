import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Merges independently sorted log runs with a stable tournament tree and aggregates equal timestamp buckets.
let run_key = Prim.Array_init<Int32>(4096, 0);
let run_amount = Prim.Array_init<Int32>(4096, 0);
let cursors = Prim.Array_init<Int32>(16, 0);
let winners = Prim.Array_init<Int32>(32, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var day : Int32 = 0;
  while (day < 24) {
    var run_id : Int32 = 0;
    while (run_id < 16) {
      var timestamp : Int32 = (run_id * 19 + day * 13) % 59;
      var index : Int32 = 0;
      while (index < 256) {
        timestamp := timestamp + (run_id * 37 + index * 97 + day * 71 + (index / 19) * 13) % 9;
        var offset : Int32 = run_id * 256 + index;
        run_key[toIndex(offset)] := timestamp;
        run_amount[toIndex(offset)] := (run_id * 19 + index * 23 + day * 17) % 101 + 1;
        index := index + 1;
      };
      cursors[toIndex(run_id)] := 0;
      winners[toIndex(16 + run_id)] := run_id;
      run_id := run_id + 1;
    };
    var node_id : Int32 = 15;
    while (node_id > 0) {
      var left : Int32 = winners[toIndex(2 * node_id)];
      var right : Int32 = winners[toIndex(2 * node_id + 1)];
      var candidate : Int32 = right;
      if (run_key[toIndex(256 * left)] <= run_key[toIndex(256 * right)]) {
        candidate := left;
      };
      winners[toIndex(node_id)] := candidate;
      node_id := node_id - 1;
    };
    var last_key : Int32 = 16384;
    var quantity : Int32 = 0;
    var input_count : Int32 = 0;
    while (input_count < 4096) {
      run_id := winners[toIndex(1)];
      var cursor : Int32 = cursors[toIndex(run_id)];
      var offset : Int32 = run_id * 256 + cursor;
      var key : Int32 = run_key[toIndex(offset)];
      if (key != last_key) {
        if (quantity > 0) {
          digest := mix(digest, last_key);
          digest := mix(digest, quantity);
        };
        last_key := key;
        quantity := 0;
      };
      quantity := quantity + run_amount[toIndex(offset)];
      digest := mix(digest, run_id);
      cursors[toIndex(run_id)] := cursor + 1;
      node_id := (16 + run_id) / 2;
      while (node_id > 0) {
        var left : Int32 = winners[toIndex(2 * node_id)];
        var right : Int32 = winners[toIndex(2 * node_id + 1)];
        var left_key : Int32 = 16384;
        var right_key : Int32 = 16384;
        var front : Int32 = cursors[toIndex(left)];
        if (front < 256) {
          left_key := run_key[toIndex(256 * left + front)];
        };
        front := cursors[toIndex(right)];
        if (front < 256) {
          right_key := run_key[toIndex(256 * right + front)];
        };
        var candidate : Int32 = right;
        if (left_key <= right_key) {
          candidate := left;
        };
        winners[toIndex(node_id)] := candidate;
        node_id := node_id / 2;
      };
      input_count := input_count + 1;
    };
    digest := mix(digest, last_key);
    digest := mix(digest, quantity);
    day := day + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
