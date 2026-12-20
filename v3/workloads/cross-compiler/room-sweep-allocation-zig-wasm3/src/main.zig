var active_heap: [2048]i32 = @splat(0);
var start_heads: [720]i32 = @splat(0);
var event_links: [2048]i32 = @splat(0);
var release_times: [2048]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Assigns rooms to recurring meeting intervals using start-time buckets and a binary heap of release times.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var day: i32 = 0;
  while (day < 24) {
    var minute: i32 = 0;
    while (minute < 720) {
      start_heads[@intCast(minute)] = 0;
      minute = minute + 1;
    }
    var event_id: i32 = 1;
    while (event_id < 2048) {
      var start: i32 = @rem(((event_id * 101) + ((@rem(event_id, 17) * day) * 13)), 720);
      if (@rem(event_id, 5) < 2) {
        start = 220 + @rem(event_id, 96);
      }
      event_links[@intCast(event_id)] = start_heads[@intCast(start)];
      start_heads[@intCast(start)] = event_id;
      release_times[@intCast(event_id)] = (start + 5) + @rem(((event_id * 19) + (day * 11)), 125);
      event_id = event_id + 1;
    }
    var used: i32 = 0;
    var peak: i32 = 0;
    minute = 0;
    while (minute < 720) {
      var removing: i32 = 1;
      while (removing > 0) {
        if (used == 0) {
          removing = 0;
        } else if (active_heap[@intCast(0)] > minute) {
          removing = 0;
        } else {
          used = used - 1;
          const replacement: i32 = active_heap[@intCast(used)];
          var slot: i32 = 0;
          var fixing: i32 = 1;
          while (fixing > 0) {
            var child: i32 = (2 * slot) + 1;
            if (child >= used) {
              fixing = 0;
            } else {
              if ((child + 1) < used) {
                if (active_heap[@intCast((child + 1))] < active_heap[@intCast(child)]) {
                  child = child + 1;
                }
              }
              if (active_heap[@intCast(child)] >= replacement) {
                fixing = 0;
              } else {
                active_heap[@intCast(slot)] = active_heap[@intCast(child)];
                slot = child;
              }
            }
          }
          active_heap[@intCast(slot)] = replacement;
        }
      }
      event_id = start_heads[@intCast(minute)];
      while (event_id > 0) {
        const release: i32 = release_times[@intCast(event_id)];
        var slot: i32 = used;
        var fixing: i32 = 1;
        while ((slot > 0 and fixing > 0)) {
          const parent: i32 = @divTrunc((slot - 1), 2);
          if (active_heap[@intCast(parent)] <= release) {
            fixing = 0;
          } else {
            active_heap[@intCast(slot)] = active_heap[@intCast(parent)];
            slot = parent;
          }
        }
        active_heap[@intCast(slot)] = release;
        used = used + 1;
        if (used > peak) {
          peak = used;
        }
        event_id = event_links[@intCast(event_id)];
      }
      digest = mix(digest, used);
      minute = minute + 1;
    }
    digest = mix(digest, peak);
    day = day + 1;
  }
  return digest;
}
