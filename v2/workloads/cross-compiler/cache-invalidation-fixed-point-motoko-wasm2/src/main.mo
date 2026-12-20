import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Expands overlapping build-cache invalidations through layered package dependencies, then schedules dirty outputs.
let dependency_left = Prim.Array_init<Int32>(1360, 0);
let dependency_right = Prim.Array_init<Int32>(1360, 0);
let invalidation = Prim.Array_init<Int32>(1360, 0);
let visited_pass = Prim.Array_init<Int32>(1360, 0);
let job_duration = Prim.Array_init<Int32>(1360, 0);
let schedule = Prim.Array_init<Int32>(1360, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var checkout_id : Int32 = 0;
  while (checkout_id < 24) {
    var node_id : Int32 = 0;
    while (node_id < 1360) {
      var stage : Int32 = node_id / 16;
      if (stage == 0) {
        dependency_left[toIndex(node_id)] := node_id;
        dependency_right[toIndex(node_id)] := node_id;
      } else {
        var parent_base : Int32 = (stage - 1) * 16;
        var stripe : Int32 = (node_id * 31 + checkout_id * 17) % 16;
        dependency_left[toIndex(node_id)] := parent_base + stripe;
        dependency_right[toIndex(node_id)] := parent_base + (stripe + 1 + stage % 11) % 16;
      };
      invalidation[toIndex(node_id)] := 0;
      visited_pass[toIndex(node_id)] := 0;
      schedule[toIndex(node_id)] := 0;
      job_duration[toIndex(node_id)] := 1 + (node_id * 47 + checkout_id * 31 + stage * 17) % 59;
      node_id := node_id + 1;
    };
    var update : Int32 = 0;
    while (update < 4) {
      var leaf : Int32 = (checkout_id * 31 + update * 47 + update / 7) % 16;
      invalidation[toIndex(leaf)] := update + 1;
      var lower : Int32 = 16 + (checkout_id * 71 + update * 13) % 640;
      invalidation[toIndex(lower)] := update + 1;
      var wave : Int32 = 0;
      var changed : Int32 = 1;
      while (changed > 0) {
        changed := 0;
        node_id := 1360;
        while (node_id > 16) {
          node_id := node_id - 1;
          if (invalidation[toIndex(node_id)] < update + 1) {
            var left : Int32 = dependency_left[toIndex(node_id)];
            var right : Int32 = dependency_right[toIndex(node_id)];
            if (invalidation[toIndex(left)] == update + 1 or invalidation[toIndex(right)] == update + 1) {
              invalidation[toIndex(node_id)] := update + 1;
              visited_pass[toIndex(node_id)] := wave + 1;
              changed := changed + 1;
            };
          };
        };
        wave := wave + 1;
      };
      node_id := 0;
      var duration : Int32 = 0;
      while (node_id < 1360) {
        if (invalidation[toIndex(node_id)] == update + 1) {
          var delay : Int32 = 0;
          if (node_id >= 16) {
            var left : Int32 = dependency_left[toIndex(node_id)];
            var right : Int32 = dependency_right[toIndex(node_id)];
            if (invalidation[toIndex(left)] == update + 1) {
              delay := schedule[toIndex(left)];
            };
            if (invalidation[toIndex(right)] == update + 1 and schedule[toIndex(right)] > delay) {
              delay := schedule[toIndex(right)];
            };
          };
          duration := delay + job_duration[toIndex(node_id)];
          schedule[toIndex(node_id)] := duration;
          digest := mix(digest, 17 * duration + visited_pass[toIndex(node_id)]);
          visited_pass[toIndex(node_id)] := 0;
        };
        node_id := node_id + 1;
      };
      digest := mix(digest, wave);
      update := update + 1;
    };
    checkout_id := checkout_id + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
