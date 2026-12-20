import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Assigns rooms to recurring meeting intervals using start-time buckets and a binary heap of release times.
let active_heap = Prim.Array_init<Int32>(2048, 0);
let start_heads = Prim.Array_init<Int32>(720, 0);
let event_links = Prim.Array_init<Int32>(2048, 0);
let release_times = Prim.Array_init<Int32>(2048, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var day : Int32 = 0;
  while (day < 24) {
    var minute : Int32 = 0;
    while (minute < 720) {
      start_heads[toIndex(minute)] := 0;
      minute := minute + 1;
    };
    var event_id : Int32 = 1;
    while (event_id < 2048) {
      var start : Int32 = (event_id * 101 + (event_id % 17) * day * 13) % 720;
      if (event_id % 5 < 2) {
        start := 220 + event_id % 96;
      };
      event_links[toIndex(event_id)] := start_heads[toIndex(start)];
      start_heads[toIndex(start)] := event_id;
      release_times[toIndex(event_id)] := start + 5 + (event_id * 19 + day * 11) % 125;
      event_id := event_id + 1;
    };
    var used : Int32 = 0;
    var peak : Int32 = 0;
    minute := 0;
    while (minute < 720) {
      var removing : Int32 = 1;
      while (removing > 0) {
        if (used == 0) {
          removing := 0;
        } else if (active_heap[toIndex(0)] > minute) {
          removing := 0;
        } else {
          used := used - 1;
          var replacement : Int32 = active_heap[toIndex(used)];
          var slot : Int32 = 0;
          var fixing : Int32 = 1;
          while (fixing > 0) {
            var child : Int32 = 2 * slot + 1;
            if (child >= used) {
              fixing := 0;
            } else {
              if (child + 1 < used) {
                if (active_heap[toIndex(child + 1)] < active_heap[toIndex(child)]) {
                  child := child + 1;
                };
              };
              if (active_heap[toIndex(child)] >= replacement) {
                fixing := 0;
              } else {
                active_heap[toIndex(slot)] := active_heap[toIndex(child)];
                slot := child;
              };
            };
          };
          active_heap[toIndex(slot)] := replacement;
        };
      };
      event_id := start_heads[toIndex(minute)];
      while (event_id > 0) {
        var release : Int32 = release_times[toIndex(event_id)];
        var slot : Int32 = used;
        var fixing : Int32 = 1;
        while (slot > 0 and fixing > 0) {
          var parent : Int32 = (slot - 1) / 2;
          if (active_heap[toIndex(parent)] <= release) {
            fixing := 0;
          } else {
            active_heap[toIndex(slot)] := active_heap[toIndex(parent)];
            slot := parent;
          };
        };
        active_heap[toIndex(slot)] := release;
        used := used + 1;
        if (used > peak) {
          peak := used;
        };
        event_id := event_links[toIndex(event_id)];
      };
      digest := mix(digest, used);
      minute := minute + 1;
    };
    digest := mix(digest, peak);
    day := day + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
