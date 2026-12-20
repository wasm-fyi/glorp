import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Resolves render-pass prerequisites into execution order and computes the resource graph critical path.
let consumers = Prim.Array_init<Int32>(3072, 0);
let edge_next = Prim.Array_init<Int32>(3072, 0);
let head_out = Prim.Array_init<Int32>(1024, 0);
let indegree = Prim.Array_init<Int32>(1024, 0);
let earliest = Prim.Array_init<Int32>(1024, 0);
let durations = Prim.Array_init<Int32>(1024, 0);
let pending = Prim.Array_init<Int32>(1024, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var scene : Int32 = 0;
  while (scene < 32) {
    var pass_id : Int32 = 0;
    while (pass_id < 1024) {
      head_out[toIndex(pass_id)] := 0;
      indegree[toIndex(pass_id)] := 0;
      earliest[toIndex(pass_id)] := 0;
      durations[toIndex(pass_id)] := 1 + (pass_id * 19 + (pass_id / 17) * 31 + scene * 13) % 57;
      pass_id := pass_id + 1;
    };
    var edge : Int32 = 0;
    pass_id := 1;
    while (pass_id < 1024) {
      var count : Int32 = 1 + (pass_id * 31 + scene * 11) % 3;
      var j : Int32 = 0;
      while (j < count) {
        var producer : Int32 = (pass_id * (19 + j) + scene * (13 + j * 19) + (pass_id / 31) * 11) % pass_id;
        consumers[toIndex(edge)] := pass_id;
        edge_next[toIndex(edge)] := head_out[toIndex(producer)];
        head_out[toIndex(producer)] := edge + 1;
        indegree[toIndex(pass_id)] := indegree[toIndex(pass_id)] + 1;
        edge := edge + 1;
        j := j + 1;
      };
      pass_id := pass_id + 1;
    };
    var read_index : Int32 = 0;
    var write_index : Int32 = 1;
    pending[toIndex(0)] := 0;
    while (read_index < write_index) {
      pass_id := pending[toIndex(read_index)];
      edge := head_out[toIndex(pass_id)];
      var finish : Int32 = earliest[toIndex(pass_id)] + durations[toIndex(pass_id)];
      while (edge > 0) {
        var consumer : Int32 = consumers[toIndex(edge - 1)];
        if (finish > earliest[toIndex(consumer)]) {
          earliest[toIndex(consumer)] := finish;
        };
        indegree[toIndex(consumer)] := indegree[toIndex(consumer)] - 1;
        if (indegree[toIndex(consumer)] == 0) {
          pending[toIndex(write_index)] := consumer;
          write_index := write_index + 1;
        };
        edge := edge_next[toIndex(edge - 1)];
      };
      read_index := read_index + 1;
    };
    pass_id := 0;
    while (pass_id < 1024) {
      digest := mix(digest, earliest[toIndex(pass_id)]);
      pass_id := pass_id + 1;
    };
    digest := mix(digest, write_index);
    scene := scene + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
