import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Simulates priority-ordered processing with time-sliced service, arrivals, and aging promotion.
let queue_head = Prim.Array_init<Int32>(8, 0);
let queue_tail = Prim.Array_init<Int32>(8, 0);
let remaining = Prim.Array_init<Int32>(8193, 0);
let arrival = Prim.Array_init<Int32>(8193, 0);
let next_ticket = Prim.Array_init<Int32>(8193, 0);
let promoted = Prim.Array_init<Int32>(8193, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var desk : Int32 = 0;
  while (desk < 34) {
    var queue_id : Int32 = 0;
    while (queue_id < 8) {
      queue_head[toIndex(queue_id)] := 0;
      queue_tail[toIndex(queue_id)] := 0;
      queue_id := queue_id + 1;
    };
    var next_id : Int32 = 1;
    var tick : Int32 = 0;
    var finished : Int32 = 0;
    var waiting : Int32 = 0;
    while (tick < 4880) {
      if ((tick * 19 + desk * 17) % 13 < 4) {
        var ticket : Int32 = next_id;
        next_id := next_id + 1;
        queue_id := (ticket * 71 + (ticket / 17) * 53 + desk * 31) % 8;
        remaining[toIndex(ticket)] := 1 + (ticket * 43 + desk * 17) % 13;
        arrival[toIndex(ticket)] := tick;
        promoted[toIndex(ticket)] := 0;
        next_ticket[toIndex(ticket)] := 0;
        if (queue_head[toIndex(queue_id)] == 0) {
          queue_head[toIndex(queue_id)] := ticket;
        } else {
          var tail_pos : Int32 = queue_tail[toIndex(queue_id)];
          next_ticket[toIndex(tail_pos)] := ticket;
        };
        queue_tail[toIndex(queue_id)] := ticket;
      };
      queue_id := 7;
      while (queue_id > 0) {
        var ticket : Int32 = queue_head[toIndex(queue_id)];
        if (ticket > 0 and tick - arrival[toIndex(ticket)] > 240 - 17 * queue_id) {
          queue_head[toIndex(queue_id)] := next_ticket[toIndex(ticket)];
          if (queue_head[toIndex(queue_id)] == 0) {
            queue_tail[toIndex(queue_id)] := 0;
          };
          next_ticket[toIndex(ticket)] := 0;
          promoted[toIndex(ticket)] := promoted[toIndex(ticket)] + 1;
          var faster : Int32 = queue_id - 1;
          if (queue_head[toIndex(faster)] == 0) {
            queue_head[toIndex(faster)] := ticket;
          } else {
            var tail_pos : Int32 = queue_tail[toIndex(faster)];
            next_ticket[toIndex(tail_pos)] := ticket;
          };
          queue_tail[toIndex(faster)] := ticket;
        };
        queue_id := queue_id - 1;
      };
      queue_id := 0;
      var scheduled : Int32 = 0;
      while (queue_id < 8 and scheduled == 0) {
        if (queue_head[toIndex(queue_id)] != 0) {
          scheduled := queue_id + 1;
        };
        queue_id := queue_id + 1;
      };
      if (scheduled > 0) {
        queue_id := scheduled - 1;
        var ticket : Int32 = queue_head[toIndex(queue_id)];
        remaining[toIndex(ticket)] := remaining[toIndex(ticket)] - 1;
        queue_head[toIndex(queue_id)] := next_ticket[toIndex(ticket)];
        if (queue_head[toIndex(queue_id)] == 0) {
          queue_tail[toIndex(queue_id)] := 0;
        };
        if (remaining[toIndex(ticket)] == 0) {
          finished := finished + 1;
          waiting := waiting + tick - arrival[toIndex(ticket)];
          digest := mix(digest, ticket);
          digest := mix(digest, promoted[toIndex(ticket)]);
        } else {
          next_ticket[toIndex(ticket)] := 0;
          if (queue_head[toIndex(queue_id)] == 0) {
            queue_head[toIndex(queue_id)] := ticket;
          } else {
            var tail_pos : Int32 = queue_tail[toIndex(queue_id)];
            next_ticket[toIndex(tail_pos)] := ticket;
          };
          queue_tail[toIndex(queue_id)] := ticket;
        };
      };
      tick := tick + 1;
    };
    digest := mix(digest, finished);
    digest := mix(digest, waiting);
    desk := desk + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
