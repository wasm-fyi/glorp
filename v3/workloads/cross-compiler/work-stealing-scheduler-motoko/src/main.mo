import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Replays a dynamically expanding job stream across worker deques with bounded work stealing and deterministic placement.
let heads = Prim.Array_init<Int32>(8, 0);
let tails = Prim.Array_init<Int32>(8, 0);
let task_ids = Prim.Array_init<Int32>(8192, 0);
let completed = Prim.Array_init<Int32>(8, 0);
let busy_until = Prim.Array_init<Int32>(8, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var execution : Int32 = 0;
  while (execution < 28) {
    var worker : Int32 = 0;
    while (worker < 8) {
      heads[toIndex(worker)] := 0;
      tails[toIndex(worker)] := 0;
      completed[toIndex(worker)] := 0;
      busy_until[toIndex(worker)] := 0;
      worker := worker + 1;
    };
    var next_task : Int32 = 1;
    var tick_index : Int32 = 0;
    var total : Int32 = 0;
    var stolen : Int32 = 0;
    while (tick_index < 2048) {
      if (tick_index % 11 == 0 and next_task < 900) {
        worker := (tick_index * 71 + execution * 13) % 8;
        var tail_pos : Int32 = tails[toIndex(worker)];
        task_ids[toIndex(worker * 1024 + tail_pos)] := next_task;
        tails[toIndex(worker)] := tail_pos + 1;
        next_task := next_task + 1;
      };
      worker := 0;
      while (worker < 8) {
        if (tick_index >= busy_until[toIndex(worker)]) {
          var job : Int32 = 0;
          if (heads[toIndex(worker)] < tails[toIndex(worker)]) {
            var tail_pos : Int32 = tails[toIndex(worker)] - 1;
            job := task_ids[toIndex(worker * 1024 + tail_pos)];
            tails[toIndex(worker)] := tail_pos;
          } else {
            var offset : Int32 = 1;
            while (offset < 8 and job == 0) {
              var victim : Int32 = (worker + offset) % 8;
              if (tails[toIndex(victim)] - heads[toIndex(victim)] > 1) {
                var head_pos : Int32 = heads[toIndex(victim)];
                job := task_ids[toIndex(victim * 1024 + head_pos)];
                heads[toIndex(victim)] := head_pos + 1;
                stolen := stolen + 1;
              };
              offset := offset + 1;
            };
          };
          if (job > 0) {
            var duration : Int32 = 1 + (job * 71 + execution * 37) % 19;
            busy_until[toIndex(worker)] := tick_index + duration;
            if ((job * 31 + execution) % 7 < 3 and next_task < 898) {
              var tail_pos : Int32 = tails[toIndex(worker)];
              task_ids[toIndex(worker * 1024 + tail_pos)] := next_task;
              task_ids[toIndex(worker * 1024 + tail_pos + 1)] := next_task + 1;
              tails[toIndex(worker)] := tail_pos + 2;
              next_task := next_task + 2;
            };
            completed[toIndex(worker)] := completed[toIndex(worker)] + duration;
            total := total + 1;
          };
        };
        worker := worker + 1;
      };
      tick_index := tick_index + 1;
    };
    digest := mix(digest, total);
    digest := mix(digest, stolen);
    worker := 0;
    while (worker < 8) {
      digest := mix(digest, completed[toIndex(worker)]);
      worker := worker + 1;
    };
    execution := execution + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
